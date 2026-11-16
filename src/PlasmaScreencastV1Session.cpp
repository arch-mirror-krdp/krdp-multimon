// SPDX-FileCopyrightText: 2023 Aleix Pol Gonzalez <aleix.pol_gonzalez@mercedes-benz.com>
//
// SPDX-License-Identifier: LGPL-2.1-only OR LGPL-3.0-only OR LicenseRef-KDE-Accepted-LGPL

#include "PlasmaScreencastV1Session.h"

#include "EiConnection.h"
#include "krdp_logging.h"
#include "screencasting_p.h"
#include <QDBusConnection>
#include <QDBusMessage>
#include <QDBusPendingCallWatcher>
#include <QDBusPendingReply>
#include <QDBusUnixFileDescriptor>
#include <QGuiApplication>
#include <QMouseEvent>
#include <QProcess>
#include <QTimer>

using namespace Qt::StringLiterals;

namespace KRdp
{

class KRDP_NO_EXPORT PlasmaScreencastV1Session::Private
{
public:
    Server *server = nullptr;

    Screencasting m_screencasting;
    std::unique_ptr<ScreencastingStream> request;
    std::unique_ptr<EiConnection> eiConnection;
    int eisCookie = 0;

    MonitorLayout layout;
    std::vector<std::unique_ptr<ScreencastingStream>> extraStreams; // virtual monitors 1..n
    QTimer arrangeTimer;
};

PlasmaScreencastV1Session::PlasmaScreencastV1Session()
    : AbstractSession()
    , d(std::make_unique<Private>())
{
    // Give KWin time to announce new outputs before positioning them
    d->arrangeTimer.setSingleShot(true);
    d->arrangeTimer.setInterval(1000);
    connect(&d->arrangeTimer, &QTimer::timeout, this, &PlasmaScreencastV1Session::arrangeOutputs);

    constexpr auto kwinService = "org.kde.KWin"_L1;
    constexpr auto kwinRemoteDesktopPath = "/org/kde/KWin/EIS/RemoteDesktop"_L1;
    constexpr auto kwinRemoteDesktopInterface = "org.kde.KWin.EIS.RemoteDesktop"_L1;
    auto msg = QDBusMessage::createMethodCall(kwinService, kwinRemoteDesktopPath, kwinRemoteDesktopInterface, "connectToEIS"_L1);
    msg.setArguments({7}); // Keyboard | Pointer | TouchScreen
    auto *watcher = new QDBusPendingCallWatcher(QDBusConnection::sessionBus().asyncCall(msg), this);
    connect(watcher, &QDBusPendingCallWatcher::finished, this, [this](QDBusPendingCallWatcher *watcher) {
        watcher->deleteLater();

        QDBusPendingReply<QDBusUnixFileDescriptor, int> reply = *watcher;
        if (reply.isError()) {
            qCWarning(KRDP) << "Failed to connect to EIS:" << reply.error();
            return;
        }
        d->eisCookie = reply.argumentAt<1>();
        d->eiConnection = std::make_unique<EiConnection>(reply.argumentAt<0>().takeFileDescriptor(), this);
        if (!d->eiConnection->isValid()) {
            qCWarning(KRDP) << "Failed to create EIS connection";
        }
    });
}

PlasmaScreencastV1Session::~PlasmaScreencastV1Session()
{
    if (d->eisCookie) {
        constexpr auto kwinService = "org.kde.KWin"_L1;
        constexpr auto kwinRemoteDesktopPath = "/org/kde/KWin/EIS/RemoteDesktop"_L1;
        constexpr auto kwinRemoteDesktopInterface = "org.kde.KWin.EIS.RemoteDesktop"_L1;
        auto msg = QDBusMessage::createMethodCall(kwinService, kwinRemoteDesktopPath, kwinRemoteDesktopInterface, QStringLiteral("disconnect"));
        msg.setArguments({d->eisCookie});
        QDBusConnection::sessionBus().send(msg);
    }
    qCDebug(KRDP) << "Closing Plasma Remote Session";
}

void PlasmaScreencastV1Session::start()
{
    if (auto vm = virtualMonitor()) {
        d->request.reset(d->m_screencasting.createVirtualMonitorStream(vm->name, vm->size, vm->dpr, Screencasting::Metadata));
    } else if (const auto streamIndex = activeStream()) {
        if (*streamIndex >= qApp->screens().size()) {
            qCWarning(KRDP) << "Invalid monitor index" << *streamIndex;
            return;
        }
        auto screen = qApp->screens().at(*streamIndex);
        d->request.reset(d->m_screencasting.createOutputStream(screen, Screencasting::Metadata));
    } else {
        d->request.reset(d->m_screencasting.createWorkspaceStream(Screencasting::Metadata));
    }
    connect(d->request.get(), &ScreencastingStream::failed, this, &PlasmaScreencastV1Session::error);
    connect(d->request.get(), &ScreencastingStream::created, this, [this](uint nodeId) {
        qCDebug(KRDP) << "Started Plasma session";

        setLogicalSize(d->request->size());
        setNodeId(nodeId);
        setStarted(true);
    });

    connect(d->request.get(), &ScreencastingStream::serial, this, [this](quint64 serial) {
        setObjectSerial(serial);
    });
}

void PlasmaScreencastV1Session::sendEvent(const std::shared_ptr<QEvent> &event)
{
    if (!isStarted() || !d->eiConnection) {
        return;
    }

    if (d->layout.size() > 1 && event->type() == QEvent::MouseMove) {
        // Client pointer coordinates are relative to the top-left of the client's monitor bounding box
        auto me = std::static_pointer_cast<QMouseEvent>(event);
        for (qsizetype i = 0; i < d->layout.size(); ++i) {
            const QRect rect = normalizedGeometry(d->layout, i);
            if (rect.contains(me->position().toPoint())) {
                auto local = std::make_shared<QMouseEvent>(QEvent::MouseMove, me->position() - rect.topLeft(), QPointF{}, me->button(), me->buttons(), me->modifiers());
                d->eiConnection->sendEvent(local, rect.size(), mappingId(i));
                return;
            }
        }
        return; // in a gap between monitors
    }

    d->eiConnection->sendEvent(event, size(), {});
}

QString PlasmaScreencastV1Session::monitorName(qsizetype index) const
{
    const QString name = virtualMonitor() ? virtualMonitor()->name : QString();
    return index == 0 ? name : u"%1 %2"_s.arg(name).arg(index + 1);
}

QString PlasmaScreencastV1Session::mappingId(qsizetype index) const
{
    // KWin names virtual outputs "Virtual-<name>" and uses the output name as EIS region mapping id
    return u"Virtual-"_s + monitorName(index);
}

void PlasmaScreencastV1Session::setMonitorLayout(const MonitorLayout &layout)
{
    const auto vm = virtualMonitor();
    if (!vm || !isValidLayout(layout)) {
        return;
    }

    d->layout = layout;
    const size_t extraCount = layout.size() - 1;
    if (d->extraStreams.size() > extraCount) {
        // Destroying the stream makes KWin remove the virtual output
        d->extraStreams.resize(extraCount);
    }
    while (d->extraStreams.size() < extraCount) {
        const int index = d->extraStreams.size() + 1;
        auto stream = d->m_screencasting.createVirtualMonitorStream(monitorName(index), layout[index].geometry.size(), vm->dpr, Screencasting::Metadata);
        if (!stream) {
            qCWarning(KRDP) << "Could not request virtual monitor" << index;
            break;
        }
        connect(stream, &ScreencastingStream::failed, this, [index](const QString &error) {
            qCWarning(KRDP) << "Virtual monitor" << index << "failed:" << error;
        });
        connect(stream, &ScreencastingStream::created, this, [this, index, stream](quint32 nodeId) {
            qCDebug(KRDP) << "Started virtual monitor" << index << monitorName(index) << "node" << nodeId;
            Q_EMIT monitorStreamStarted(index, nodeId, stream->objectSerial());
            d->arrangeTimer.start();
        });
        d->extraStreams.emplace_back(stream);
    }
    d->arrangeTimer.start();
}

void PlasmaScreencastV1Session::arrangeOutputs()
{
    // shortcut: positions outputs by running kscreen-doctor (ships with Plasma) instead of speaking
    // kde_output_management_v2; replace once upstream krdp arranges its virtual monitors itself.
    if (d->layout.size() < 2) {
        return;
    }

    QHash<QString, QRect> wanted;
    for (qsizetype i = 0; i < d->layout.size(); ++i) {
        wanted.insert(mappingId(i), normalizedGeometry(d->layout, i));
    }

    // Keep the client's arrangement, placed to the right of every other output
    int anchorX = 0;
    QStringList present;
    for (const QScreen *screen : qApp->screens()) {
        if (wanted.contains(screen->name())) {
            present.append(screen->name());
        } else {
            anchorX = std::max(anchorX, screen->geometry().right() + 1);
        }
    }

    QStringList args;
    for (const QString &name : std::as_const(present)) {
        const QRect rect = wanted.value(name);
        args.append(u"output.%1.position.%2,%3"_s.arg(name).arg(anchorX + rect.x()).arg(rect.y()));
    }
    if (args.isEmpty()) {
        return;
    }

    qCDebug(KRDP) << "Arranging virtual monitors: kscreen-doctor" << args;
    if (!QProcess::startDetached(u"kscreen-doctor"_s, args)) {
        qCWarning(KRDP) << "Could not run kscreen-doctor, virtual monitors keep KWin's default arrangement";
    }
}
}

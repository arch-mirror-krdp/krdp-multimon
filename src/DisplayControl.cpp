// SPDX-FileCopyrightText: 2025 David Edmundson <davidedmundson@kde.org>
//
// SPDX-License-Identifier: LGPL-2.1-only OR LGPL-3.0-only OR LicenseRef-KDE-Accepted-LGPL

#include "DisplayControl.h"
#include "PeerContext_p.h"
#include "RdpConnection.h"
#include "Server.h"

#include <algorithm>

#include <QDebug>
#include <QSize>

#include <freerdp/peer.h>

#include "krdp_logging.h"

using namespace KRdp;

static UINT display_control_receive_monitor_layout(DispServerContext *context, const DISPLAY_CONTROL_MONITOR_LAYOUT_PDU *pdu)
{
    // FreeRDP already rejects layouts with more than MaxNumMonitors entries.
    if (pdu->NumMonitors < 1) {
        return CHANNEL_RC_BAD_CHANNEL;
    }

    MonitorLayout layout;
    for (UINT32 i = 0; i < pdu->NumMonitors; ++i) {
        const auto &monitor = pdu->Monitors[i];
        layout.append({QRect(monitor.Left, monitor.Top, monitor.Width, monitor.Height), (monitor.Flags & DISPLAY_CONTROL_MONITOR_PRIMARY) != 0});
    }

    auto c = static_cast<DisplayControl *>(context->custom);
    if (layout.size() == 1) {
        Q_EMIT c->requestedScreenSizeChanged(layout.first().geometry.size());
    }
    Q_EMIT c->requestedLayoutChanged(layout);

    return CHANNEL_RC_OK;
}

DisplayControl::DisplayControl(RdpConnection *session)
    : m_session(session)
{
}

bool DisplayControl::initialize()
{
    if (m_dispManager) {
        return true;
    }

    auto peerContext = reinterpret_cast<PeerContext *>(m_session->rdpPeer()->context);

    m_dispManager = disp_server_context_new(peerContext->virtualChannelManager);
    if (!m_dispManager) {
        qCWarning(KRDP) << "Failed creating DisplayControl context";
        return false;
    }

    m_dispManager->rdpcontext = m_session->rdpPeer()->context;
    m_dispManager->custom = this;

    m_dispManager->DispMonitorLayout = display_control_receive_monitor_layout;

    m_dispManager->MaxNumMonitors = std::clamp(m_session->server()->maxMonitorCount(), 1, MaximumMonitorCount);
    m_dispManager->MaxMonitorAreaFactorA = 8192;
    m_dispManager->MaxMonitorAreaFactorB = 8192;

    if (m_dispManager->Open(m_dispManager) != CHANNEL_RC_OK) {
        qCWarning(KRDP) << "Could not open DisplayControl context";
        return false;
    }
    if (m_dispManager->DisplayControlCaps(m_dispManager) != CHANNEL_RC_OK) {
        qCWarning(KRDP) << "Could not advertise DisplayControl capabilities";
        return false;
    }

    return true;
}

void DisplayControl::close()
{
    if (m_dispManager) {
        disp_server_context_free(m_dispManager);
        m_dispManager = nullptr;
    }
}

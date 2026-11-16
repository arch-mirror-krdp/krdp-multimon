// SPDX-FileCopyrightText: 2026 KRdp multi-monitor fork
// SPDX-License-Identifier: LGPL-2.1-only OR LGPL-3.0-only OR LicenseRef-KDE-Accepted-LGPL

#include <QTest>

#include "MonitorLayout.h"

using namespace KRdp;

class MonitorLayoutTest : public QObject
{
    Q_OBJECT
private Q_SLOTS:
    void normalizesAroundNegativeOrigins()
    {
        // Secondary left of and above the primary, as mstsc reports it
        const MonitorLayout layout{{QRect(0, 0, 1920, 1080), true}, {QRect(-1280, -200, 1280, 1024), false}};
        QCOMPARE(layoutBounds(layout), QRect(-1280, -200, 3200, 1280));
        QCOMPARE(normalizedGeometry(layout, 0), QRect(1280, 200, 1920, 1080));
        QCOMPARE(normalizedGeometry(layout, 1), QRect(0, 0, 1280, 1024));
    }

    void validatesClientInput()
    {
        const Monitor fullHd{QRect(0, 0, 1920, 1080), true};
        QVERIFY(isValidLayout({fullHd}));
        QVERIFY(!isValidLayout({}));
        QVERIFY(!isValidLayout({{QRect(0, 0, 0, 1080), true}}));
        QVERIFY(!isValidLayout({{QRect(0, 0, MaximumMonitorSize + 1, 1080), true}}));
        QVERIFY(!isValidLayout({fullHd, {QRect(MaximumDesktopSize, 0, 1920, 1080), false}}));

        MonitorLayout sixteen;
        for (int i = 0; i < MaximumMonitorCount; ++i) {
            sixteen.append({QRect(i * 1920, 0, 1920, 1080), i == 0});
        }
        QVERIFY(isValidLayout(sixteen));
        sixteen.append({QRect(0, 1080, 1920, 1080), false});
        QVERIFY(!isValidLayout(sixteen));
    }
};

QTEST_GUILESS_MAIN(MonitorLayoutTest)

#include "monitorlayouttest.moc"

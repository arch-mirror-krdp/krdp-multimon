// SPDX-FileCopyrightText: 2026 KRdp multi-monitor fork
//
// SPDX-License-Identifier: LGPL-2.1-only OR LGPL-3.0-only OR LicenseRef-KDE-Accepted-LGPL

#pragma once

#include <QList>
#include <QRect>

namespace KRdp
{

/**
 * One client monitor in client desktop coordinates (the primary monitor is at 0,0,
 * others may have negative coordinates).
 */
struct Monitor {
    QRect geometry;
    bool primary = false;

    bool operator==(const Monitor &other) const = default;
};

using MonitorLayout = QList<Monitor>;

// MS-RDPBCGR 2.2.1.3.6 and MS-RDPEDISP 2.2.2.2 both cap the monitor count at 16.
constexpr int MaximumMonitorCount = 16;
constexpr int MaximumMonitorSize = 8192;
constexpr int MaximumDesktopSize = 32766;

inline QRect layoutBounds(const MonitorLayout &layout)
{
    QRect bounds;
    for (const auto &monitor : layout) {
        bounds |= monitor.geometry;
    }
    return bounds;
}

/**
 * The monitor's rectangle relative to the top-left of the layout's bounding box. This is the
 * coordinate space of the RDPGFX output buffer and of client pointer events.
 */
inline QRect normalizedGeometry(const MonitorLayout &layout, qsizetype index)
{
    return layout.at(index).geometry.translated(-layoutBounds(layout).topLeft());
}

// The layout comes from the client, so it is validated before it reaches KWin or the encoder.
inline bool isValidLayout(const MonitorLayout &layout)
{
    if (layout.isEmpty() || layout.size() > MaximumMonitorCount) {
        return false;
    }
    for (const auto &monitor : layout) {
        if (monitor.geometry.width() < 1 || monitor.geometry.height() < 1 || monitor.geometry.width() > MaximumMonitorSize
            || monitor.geometry.height() > MaximumMonitorSize) {
            return false;
        }
    }
    const QRect bounds = layoutBounds(layout);
    return bounds.width() <= MaximumDesktopSize && bounds.height() <= MaximumDesktopSize;
}

}

import QtQuick
import qs.Common
import qs.Widgets
import qs.Modules.Plugins

PluginSettings {
    id: root
    pluginId: "duxHerdrFleet"

    StyledText {
        width: parent.width
        text: I18n.trFor("duxHerdrFleet", "Dux Herdr Fleet")
        font.pixelSize: Theme.fontSizeLarge
        font.weight: Font.Medium
        color: Theme.surfaceText
    }

    StyledText {
        width: parent.width
        text: I18n.trFor("duxHerdrFleet", "Real-time multi-machine agent fleet monitor and quick triage controller for Herdr Desktop App (`herdr-app`) and `herdr-core` (`hc`). Left-click opens the popout, right-click refreshes, middle-click focuses or opens Herdr.")
        font.pixelSize: Theme.fontSizeSmall
        color: Theme.surfaceVariantText
        wrapMode: Text.WordWrap
    }

    SelectionSetting {
        settingKey: "pillDisplayMode"
        label: I18n.trFor("duxHerdrFleet", "Bar pill counters")
        description: I18n.trFor("duxHerdrFleet", "Display per-state counts (blocked, done, working, idle) next to the Herdr logo instead of a single total")
        options: [
            { label: I18n.trFor("duxHerdrFleet", "By state (blocked · done · working · idle)"), value: "byState" },
            { label: I18n.trFor("duxHerdrFleet", "Active states only (blocked · done · working)"), value: "activeStates" },
            { label: I18n.trFor("duxHerdrFleet", "Total agents"), value: "total" },
            { label: I18n.trFor("duxHerdrFleet", "Herdr logo only"), value: "iconOnly" }
        ]
        defaultValue: "byState"
    }

    SelectionSetting {
        settingKey: "defaultSortMode"
        label: I18n.trFor("duxHerdrFleet", "Default agent grouping")
        description: I18n.trFor("duxHerdrFleet", "Priority matches Herdr's Agents section (Pinned → Needs you → Done → Working → Idle); Space groups agents by workspace")
        options: [
            { label: I18n.trFor("duxHerdrFleet", "Priority (Herdr Agents order)"), value: "priority" },
            { label: I18n.trFor("duxHerdrFleet", "Grouped by space"), value: "space" }
        ]
        defaultValue: "priority"
    }

    ToggleSetting {
        settingKey: "autoCollapseIdle"
        label: I18n.trFor("duxHerdrFleet", "Auto-collapse Idle when agents need you or are active")
        description: I18n.trFor("duxHerdrFleet", "Starts the Idle section folded when there are blocked, done, or working agents above it")
        defaultValue: false
    }

    SelectionSetting {
        settingKey: "notificationMode"
        label: I18n.trFor("duxHerdrFleet", "Desktop alerts (when Herdr is unfocused)")
        description: I18n.trFor("duxHerdrFleet", "Posts clickable Dux Shell notifications from live `hc events` transitions while Herdr Desktop App does not hold window focus")
        options: [
            { label: I18n.trFor("duxHerdrFleet", "Needs you & errors only"), value: "blocked" },
            { label: I18n.trFor("duxHerdrFleet", "Needs you, errors & finished turns"), value: "all" },
            { label: I18n.trFor("duxHerdrFleet", "Off"), value: "off" }
        ]
        defaultValue: "blocked"
    }

    ToggleSetting {
        settingKey: "includeEmptySpaces"
        label: I18n.trFor("duxHerdrFleet", "Show spaces without active agents")
        description: I18n.trFor("duxHerdrFleet", "Includes open spaces in Grouped by space view even when they only run plain shells")
        defaultValue: false
    }

    ToggleSetting {
        settingKey: "includeSettledTabs"
        label: I18n.trFor("duxHerdrFleet", "Show settled tabs when idle or working")
        description: I18n.trFor("duxHerdrFleet", "Tabs tucked away with `tab.settle` stay hidden unless an agent needs you or finishes, or when enabled here")
        defaultValue: false
    }
}

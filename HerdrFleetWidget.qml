import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Wayland
import qs.Common
import qs.Widgets
import qs.DCommon.Widgets
import qs.Services
import qs.Modules.Plugins
import "." as Local

PluginComponent {
    id: root

    readonly property int barLabelSize: {
        var sz = Theme.barTextSize(barThickness, barConfig ? barConfig.fontScale : undefined, barConfig ? barConfig.maximizeWidgetText : undefined);
        return (sz && sz > 0) ? sz : Theme.fontSizeSmall;
    }
    readonly property color barThemeSurface: {
        if (typeof SettingsData !== "undefined" && typeof SettingsData.barSurfaceColor === "function")
            return SettingsData.barSurfaceColor(root.barConfig);
        return Theme.widgetBaseBackgroundColor;
    }
    readonly property real barThemeAlpha: {
        var wAlpha = (typeof SettingsData !== "undefined" && typeof SettingsData.barWidgetTransparency === "function")
            ? SettingsData.barWidgetTransparency(root.barConfig)
            : (root.barConfig?.widgetTransparency ?? 0);
        var bAlpha = (typeof SettingsData !== "undefined" && typeof SettingsData.barTransparency === "function")
            ? SettingsData.barTransparency(root.barConfig)
            : (root.barConfig?.transparency ?? 0.35);
        if (wAlpha > 0.15 && !(root.barConfig?.noBackground ?? false))
            return Math.max(0.16, Math.min(0.34, wAlpha * 0.38));
        return Math.max(0.24, Math.min(0.44, bAlpha + 0.12));
    }

    readonly property string rawPillMode: pluginData.pillDisplayMode || "byState"
    readonly property string pillDisplayMode: {
        if (rawPillMode === "breakdown")
            return "byState";
        if (rawPillMode === "activeOnly")
            return "activeStates";
        return rawPillMode;
    }
    readonly property string defaultSortMode: pluginData.defaultSortMode || "priority"
    readonly property bool autoCollapseIdle: pluginData.autoCollapseIdle ?? false
    readonly property string notificationMode: pluginData.notificationMode || "blocked"
    readonly property bool includeEmptySpaces: pluginData.includeEmptySpaces ?? false
    readonly property bool includeSettledTabs: pluginData.includeSettledTabs ?? false

    readonly property string pluginDir: PluginService.getPluginPath("duxHerdrFleet")
    readonly property string collectorScript: pluginDir + "/collect-fleet"
    readonly property string focusScript: pluginDir + "/focus-target"
    readonly property string herdrIconPath: pluginDir + "/assets/herdr-ram.svg"

    readonly property bool isPrimaryInstance: {
        var roots = Local.HerdrFleetController.liveRoots || [];
        return roots.length > 0 && roots[0] === root;
    }

    // ── Cross-Monitor Shared Reactive State (Hot-Reload Safe) ──
    PluginGlobalVar {
        id: sharedFleet
        varName: "v2FleetData"
        defaultValue: ({
            ok: false,
            app_running: false,
            core_version: "",
            herdr_sort: "priority",
            totals: {
                machines_total: 0,
                machines_reachable: 0,
                machines_needs_login: 0,
                spaces: 0,
                agents: 0,
                blocked: 0,
                done: 0,
                unseen_done: 0,
                working: 0,
                idle: 0,
                pinned: 0,
                headless: 0,
                finished: 0,
                finished_failed: 0
            },
            machines: [],
            priority_groups: [],
            space_groups: [],
            agents: [],
            headless: [],
            finished: [],
            launch: {
                machines: ["local"],
                agents: [],
                agents_by_machine: ({})
            }
        })
    }
    PluginGlobalVar {
        id: sharedStreamLive
        varName: "v2StreamLive"
        defaultValue: false
    }
    PluginGlobalVar {
        id: sharedRefreshing
        varName: "v2IsRefreshing"
        defaultValue: false
    }
    PluginGlobalVar {
        id: sharedSortMode
        varName: "v2SortMode"
        defaultValue: ""
    }
    PluginGlobalVar {
        id: sharedSelectedMachine
        varName: "v2SelectedMachine"
        defaultValue: "all"
    }
    PluginGlobalVar {
        id: sharedSelectedStatus
        varName: "v2SelectedStatus"
        defaultValue: "all"
    }
    PluginGlobalVar {
        id: sharedSearchQuery
        varName: "v2SearchQuery"
        defaultValue: ""
    }
    PluginGlobalVar {
        id: sharedFoldedGroups
        varName: "v2FoldedGroups"
        defaultValue: ({})
    }
    PluginGlobalVar {
        id: sharedFoldedParents
        varName: "v2FoldedParents"
        defaultValue: ({})
    }

    readonly property var fleet: sharedFleet.value || ({ totals: {}, machines: [], priority_groups: [], space_groups: [], agents: [], headless: [], finished: [], launch: {} })
    readonly property var totals: fleet.totals || ({
        machines_total: 0,
        machines_reachable: 0,
        machines_needs_login: 0,
        spaces: 0,
        agents: 0,
        blocked: 0,
        done: 0,
        unseen_done: 0,
        working: 0,
        idle: 0,
        pinned: 0,
        headless: 0,
        finished: 0,
        finished_failed: 0
    })
    readonly property var machines: fleet.machines || []
    readonly property string selectedMachine: sharedSelectedMachine.value || "all"
    readonly property string selectedStatus: sharedSelectedStatus.value || "all"
    readonly property string searchQuery: (sharedSearchQuery.value || "").trim().toLowerCase()
    readonly property string sortMode: sharedSortMode.value || defaultSortMode
    readonly property bool hasActiveFilter: searchQuery.length > 0 || selectedStatus !== "all" || selectedMachine !== "all"

    // Per-instance popout UI & inline triage state
    property var fleetPopout: null
    property bool fleetOpenRequested: false
    property real fleetOpenRequestedAt: 0
    property bool autoCollapsedIdleApplied: false
    property string expandedAddr: ""
    property string previewText: ""
    property bool previewLoading: false
    property string triageStatusMsg: ""
    property bool triageSending: false
    property string confirmKillAddr: ""
    property bool showNewDrawer: false
    property bool showHeadlessSection: false
    property bool showFinishedSection: false
    property bool lastHerdrFocused: false

    Component.onCompleted: {
        Local.HerdrFleetController.registerRoot(root);
        root.lastHerdrFocused = root.isHerdrWindowFocused();
        Qt.callLater(root.ensureStreamRunning);
    }
    Component.onDestruction: {
        watchProc.running = false;
        Local.HerdrFleetController.unregisterRoot(root);
    }

    onIsPrimaryInstanceChanged: Qt.callLater(root.ensureStreamRunning)
    onNotificationModeChanged: root.restartStream()
    onIncludeEmptySpacesChanged: root.restartStream()
    onIncludeSettledTabsChanged: root.restartStream()

    pillRightClickAction: () => root.refreshNow()

    // ── Background Real-Time Stream (`hc events --json`) on Primary Instance ──
    function ensureStreamRunning() {
        if (!root.isPrimaryInstance || !root.pluginId || !root.pluginDir) {
            if (watchProc.running && !root.isPrimaryInstance)
                watchProc.running = false;
            return;
        }
        if (!watchProc.running) {
            watchProc.command = [
                "python3",
                root.collectorScript,
                "--watch",
                "--control-stdin",
                "--notify-mode", root.notificationMode,
                "--include-empty-spaces", root.includeEmptySpaces ? "1" : "0",
                "--include-settled", root.includeSettledTabs ? "1" : "0"
            ];
            watchProc.running = true;
        }
    }

    function sendStreamCommand(cmd) {
        if (!cmd)
            return false;
        if (root.isPrimaryInstance) {
            if (!watchProc.running)
                return false;
            try {
                watchProc.write(cmd + "\n");
                return true;
            } catch (e) {
                return false;
            }
        }
        var roots = Local.HerdrFleetController.liveRoots || [];
        if (roots.length > 0 && roots[0] && roots[0] !== root && typeof roots[0].sendStreamCommand === "function")
            return roots[0].sendStreamCommand(cmd);
        return false;
    }

    function restartStream() {
        if (!root.isPrimaryInstance)
            return;
        reconnectTimer.stop();
        if (watchProc.running)
            watchProc.running = false;
        Qt.callLater(root.ensureStreamRunning);
        Qt.callLater(root.refreshNow);
    }

    function applyFleetPayload(rawLine) {
        var trimmed = (rawLine || "").trim();
        if (!trimmed)
            return;
        try {
            var parsed = JSON.parse(trimmed);
            if (parsed && parsed.type === "alert") {
                if (root.isPrimaryInstance && root.notificationMode !== "off" && !root.isHerdrWindowFocused() && root.pluginDir && parsed.address) {
                    Quickshell.execDetached([
                        "python3",
                        root.focusScript,
                        "notify-agent",
                        parsed.address || "",
                        parsed.summary || "Dux Herdr Fleet",
                        parsed.body || "",
                        parsed.urgency || "normal"
                    ]);
                }
                return;
            }
            refreshTimeoutTimer.stop();
            sharedRefreshing.set(false);
            sharedFleet.set(parsed);
            if (root.autoCollapseIdle && !root.autoCollapsedIdleApplied) {
                var t = parsed.totals || {};
                if (((t.blocked || 0) + (t.done || 0) + (t.working || 0)) > 0 && (t.idle || 0) > 0) {
                    var nextFolded = Object.assign({}, sharedFoldedGroups.value || {});
                    if (nextFolded["sec-idle"] === undefined)
                        nextFolded["sec-idle"] = true;
                    sharedFoldedGroups.set(nextFolded);
                    root.autoCollapsedIdleApplied = true;
                }
            }
        } catch (e) {}
    }

    function refreshNow(fullResync) {
        if (!root.pluginId || !root.pluginDir)
            return;
        if (root.isPrimaryInstance)
            root.ensureStreamRunning();
        var cmd = (fullResync === undefined || fullResync) ? "resync" : "refresh";
        if (root.sendStreamCommand(cmd)) {
            sharedRefreshing.set(true);
            refreshTimeoutTimer.restart();
            if (root.expandedAddr)
                root.readTerminalPreview(root.expandedAddr);
            return;
        }
        if (oneShotProc.running)
            return;
        sharedRefreshing.set(true);
        refreshTimeoutTimer.restart();
        oneShotProc.command = [
            "python3",
            root.collectorScript,
            "--include-empty-spaces", root.includeEmptySpaces ? "1" : "0",
            "--include-settled", root.includeSettledTabs ? "1" : "0"
        ];
        oneShotProc.running = true;
        if (root.expandedAddr)
            root.readTerminalPreview(root.expandedAddr);
    }

    Process {
        id: watchProc
        running: false
        stdinEnabled: true

        stdout: SplitParser {
            onRead: line => root.applyFleetPayload(line)
        }

        onStarted: sharedStreamLive.set(true)

        onExited: {
            if (root.isPrimaryInstance) {
                sharedStreamLive.set(false);
                reconnectTimer.restart();
            }
        }
    }

    Process {
        id: oneShotProc
        running: false

        stdout: StdioCollector {
            onStreamFinished: {
                refreshTimeoutTimer.stop();
                sharedRefreshing.set(false);
                if (!sharedStreamLive.value)
                    root.applyFleetPayload(text);
            }
        }

        onExited: {
            refreshTimeoutTimer.stop();
            sharedRefreshing.set(false);
        }
    }

    Process {
        id: readProc
        running: false
        property string targetAddr: ""

        stdout: StdioCollector {
            onStreamFinished: {
                root.previewLoading = false;
                var raw = (text || "").trim();
                if (!raw || readProc.targetAddr !== root.expandedAddr)
                    return;
                try {
                    var res = JSON.parse(raw);
                    if (res.ok)
                        root.previewText = res.text || "";
                    else
                        root.previewText = res.error ? ("(" + res.error + ")") : "";
                } catch (e) {}
            }
        }

        onExited: root.previewLoading = false
    }

    Process {
        id: actionProc
        running: false
        property var pendingCallback: null
        property string refreshPreviewAddr: ""

        stdout: StdioCollector {
            onStreamFinished: {
                root.triageSending = false;
                var raw = (text || "").trim();
                var ok = false;
                var errMsg = "";
                if (raw) {
                    try {
                        var res = JSON.parse(raw);
                        ok = !!res.ok;
                        errMsg = res.error || "";
                    } catch (e) {}
                }
                if (actionProc.pendingCallback) {
                    var cb = actionProc.pendingCallback;
                    actionProc.pendingCallback = null;
                    cb(ok, errMsg);
                }
                if (actionProc.refreshPreviewAddr && actionProc.refreshPreviewAddr === root.expandedAddr)
                    previewRefreshTimer.restart();
                delayedRefreshTimer.restart();
            }
        }

        onExited: root.triageSending = false
    }

    Timer {
        id: reconnectTimer
        interval: 2500
        repeat: false
        onTriggered: root.ensureStreamRunning()
    }

    Timer {
        id: refreshTimeoutTimer
        interval: 1500
        repeat: false
        onTriggered: sharedRefreshing.set(false)
    }

    Timer {
        id: delayedRefreshTimer
        interval: 180
        repeat: false
        onTriggered: root.refreshNow(false)
    }

    Timer {
        id: followUpRefreshTimer
        interval: 900
        repeat: false
        onTriggered: root.sendStreamCommand("refresh")
    }

    Timer {
        id: focusSyncTimer
        interval: 60
        repeat: false
        onTriggered: root.sendStreamCommand("refresh")
    }

    Connections {
        target: ToplevelManager
        enabled: root.isPrimaryInstance
        function onActiveToplevelChanged() {
            var nowFocused = root.isHerdrWindowFocused();
            if (nowFocused !== root.lastHerdrFocused) {
                root.lastHerdrFocused = nowFocused;
                focusSyncTimer.restart();
            }
        }
    }

    Timer {
        id: previewRefreshTimer
        interval: 340
        repeat: false
        onTriggered: {
            if (root.expandedAddr)
                root.readTerminalPreview(root.expandedAddr);
        }
    }

    Timer {
        id: confirmResetTimer
        interval: 3500
        repeat: false
        onTriggered: root.confirmKillAddr = ""
    }

    Timer {
        id: livePreviewPoller
        interval: 2800
        repeat: true
        running: root.expandedAddr !== "" && root.isPopoutOpen()
        onTriggered: root.readTerminalPreview(root.expandedAddr)
    }

    Timer {
        id: herdrActivateTimer
        property int attempts: 0
        interval: 80
        repeat: true
        onTriggered: {
            attempts += 1;
            var found = root.activateHerdrToplevel();
            if ((found && root.isHerdrWindowFocused()) || attempts >= 25)
                stop();
        }
    }

    // ── Cross-Compositor Wayland Window Focus (ToplevelManager + CompositorService) ──
    function isHerdrToplevel(tl) {
        if (!tl)
            return false;
        var appId = (tl.appId || tl.app_id || "").toLowerCase();
        if (appId)
            return appId === "herdr-app" || appId === "herdr" || appId === "dev.herdr.herdr" || appId.indexOf("herdr-app") >= 0;
        var title = (tl.title || "").trim().toLowerCase();
        return title === "herdr";
    }

    function findHerdrToplevel() {
        var list = ToplevelManager.toplevels?.values || [];
        var firstMatch = null;
        for (var i = 0; i < list.length; i++) {
            var tl = list[i];
            if (!root.isHerdrToplevel(tl))
                continue;
            if (tl.activated)
                return tl;
            if (!firstMatch)
                firstMatch = tl;
        }
        return firstMatch;
    }

    function isHerdrWindowFocused() {
        if (root.isHerdrToplevel(ToplevelManager.activeToplevel))
            return true;
        if (CompositorService.isNiri && NiriService.windows) {
            for (var i = 0; i < NiriService.windows.length; i++) {
                var w = NiriService.windows[i];
                if (w && w.is_focused && root.isHerdrToplevel(w))
                    return true;
            }
        }
        return false;
    }

    function activateHerdrToplevel() {
        var tl = root.findHerdrToplevel();
        if (!tl)
            return false;
        CompositorService.activateToplevel(tl);
        return true;
    }

    function requestHerdrWindowActivation() {
        herdrActivateTimer.attempts = 0;
        Qt.callLater(() => {
            root.activateHerdrToplevel();
            if (!root.isHerdrWindowFocused())
                herdrActivateTimer.restart();
        });
    }

    // ── Fold & Inline Triage Actions ──
    function toggleGroupFold(groupId) {
        var next = Object.assign({}, sharedFoldedGroups.value || {});
        next[groupId] = !next[groupId];
        sharedFoldedGroups.set(next);
    }

    function isGroupFolded(groupId) {
        var fg = sharedFoldedGroups.value;
        return !!(fg && fg[groupId]);
    }

    function toggleParentFold(addr) {
        var next = Object.assign({}, sharedFoldedParents.value || {});
        next[addr] = !next[addr];
        sharedFoldedParents.set(next);
    }

    function isParentFolded(addr) {
        var fp = sharedFoldedParents.value;
        return !!(fp && fp[addr]);
    }

    function toggleExpanded(addr) {
        root.confirmKillAddr = "";
        root.triageStatusMsg = "";
        if (root.expandedAddr === addr) {
            root.expandedAddr = "";
            root.previewText = "";
            return;
        }
        root.expandedAddr = addr;
        root.previewText = "";
        root.readTerminalPreview(addr);
    }

    function readTerminalPreview(addr) {
        if (!addr || !root.pluginDir || readProc.running)
            return;
        root.previewLoading = true;
        readProc.targetAddr = addr;
        readProc.command = ["python3", root.focusScript, "read", addr, "15"];
        readProc.running = true;
    }

    function sendQuickReply(addr, text, isBlocked, callback) {
        var msg = (text || "").trim();
        if (!addr || !msg || !root.pluginDir || actionProc.running)
            return;
        root.triageSending = true;
        root.triageStatusMsg = "";
        actionProc.pendingCallback = callback || null;
        actionProc.refreshPreviewAddr = addr;
        var cmd = ["python3", root.focusScript, "send", addr, msg];
        if (isBlocked)
            cmd.push("--force");
        actionProc.command = cmd;
        actionProc.running = true;
    }

    function interruptAgent(addr) {
        if (!addr || !root.pluginDir || actionProc.running)
            return;
        actionProc.pendingCallback = null;
        actionProc.refreshPreviewAddr = addr;
        actionProc.command = ["python3", root.focusScript, "interrupt", addr];
        actionProc.running = true;
    }

    function togglePin(addr, currentlyPinned) {
        if (!addr || !root.pluginDir)
            return;
        Quickshell.execDetached(["python3", root.focusScript, "pin", addr, (!currentlyPinned) ? "true" : "false"]);
        delayedRefreshTimer.restart();
    }

    function killTerminal(addr) {
        if (!addr || !root.pluginDir)
            return;
        if (root.confirmKillAddr !== addr) {
            root.confirmKillAddr = addr;
            confirmResetTimer.restart();
            return;
        }
        root.confirmKillAddr = "";
        if (root.expandedAddr === addr) {
            root.expandedAddr = "";
            root.previewText = "";
        }
        Quickshell.execDetached(["python3", root.focusScript, "kill", addr]);
        delayedRefreshTimer.restart();
    }

    function removeFinished(addr) {
        if (!addr || !root.pluginDir)
            return;
        if (root.expandedAddr === addr) {
            root.expandedAddr = "";
            root.previewText = "";
        }
        Quickshell.execDetached(["python3", root.focusScript, "rm", addr]);
        delayedRefreshTimer.restart();
    }

    function clearAllFinished() {
        if (!root.pluginDir || actionProc.running)
            return;
        actionProc.pendingCallback = null;
        actionProc.refreshPreviewAddr = "";
        actionProc.command = ["python3", root.focusScript, "rm-all-finished"];
        actionProc.running = true;
    }

    function spawnNew(mode, machine, argvList, folder, name, task) {
        if (!root.pluginDir)
            return;
        root.showNewDrawer = false;
        if (mode !== "bg") {
            root.closePopoutImmediately();
            root.requestHerdrWindowActivation();
        }
        Quickshell.execDetached([
            "python3",
            root.focusScript,
            "spawn",
            mode || "space",
            machine || "local",
            JSON.stringify(argvList || []),
            folder || "",
            name || "",
            task || ""
        ]);
        delayedRefreshTimer.restart();
    }

    // ── Control Center Integration ──
    ccWidgetIcon: "hub"
    ccWidgetPrimaryText: I18n.trFor("duxHerdrFleet", "Herdr Fleet")
    ccWidgetSecondaryText: root.stateSummaryText
    ccWidgetIsActive: ((totals.blocked || 0) + (totals.done || 0) + (totals.working || 0)) > 0
    onCcWidgetToggled: root.focusHerdrWindow()

    ccDetailContent: Component {
        StyledRect {
            width: parent ? parent.width : Theme.smallBreakpoint
            implicitHeight: ccCol.implicitHeight + Theme.spacingM * 2
            radius: Theme.cornerRadius
            color: Theme.surfaceContainerHigh

            Column {
                id: ccCol
                anchors.left: parent.left
                anchors.right: parent.right
                anchors.top: parent.top
                anchors.margins: Theme.spacingM
                spacing: Theme.spacingXS

                StyledText {
                    width: parent.width
                    visible: (root.fleet.agents || []).length === 0
                    text: I18n.trFor("duxHerdrFleet", "No active Herdr agents")
                    font.pixelSize: Theme.fontSizeSmall
                    color: Theme.surfaceVariantText
                }

                Repeater {
                    model: (root.fleet.agents || []).slice(0, 6)

                    delegate: StyledRect {
                        id: ccRowCard
                        required property var modelData
                        width: ccCol.width
                        height: ccItemRow.implicitHeight + Theme.spacingXS * 2
                        radius: Theme.cornerRadiusSmall
                        color: ccItemMouse.containsMouse ? Theme.surfaceContainerHighest : Theme.surfaceContainer

                        Row {
                            id: ccItemRow
                            anchors.left: parent.left
                            anchors.right: parent.right
                            anchors.verticalCenter: parent.verticalCenter
                            anchors.leftMargin: Theme.spacingS
                            anchors.rightMargin: Theme.spacingS
                            spacing: Theme.spacingS

                            Rectangle {
                                width: Math.round(Theme.fontSizeSmall * 0.6)
                                height: width
                                radius: Theme.cornerRadiusFull
                                anchors.verticalCenter: parent.verticalCenter
                                color: ccRowCard.modelData.agent_status === "idle" ? "transparent" : root.statusColor(ccRowCard.modelData.agent_status)
                                border.width: ccRowCard.modelData.agent_status === "idle" ? Theme.outlineWidth : 0
                                border.color: Theme.surfaceVariantText
                            }

                            StyledText {
                                width: parent.width - Theme.spacingXL * 3
                                elide: Text.ElideRight
                                text: (ccRowCard.modelData.agent || "") + "  " + (ccRowCard.modelData.title || "")
                                font.pixelSize: Theme.fontSizeSmall
                                color: Theme.surfaceText
                                anchors.verticalCenter: parent.verticalCenter
                            }

                            StyledText {
                                text: ccRowCard.modelData.duration || ""
                                font.pixelSize: Theme.fontSizeSmall
                                color: Theme.surfaceVariantText
                                anchors.verticalCenter: parent.verticalCenter
                            }
                        }

                        MouseArea {
                            id: ccItemMouse
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: root.focusAgent(ccRowCard.modelData)
                        }
                    }
                }
            }
        }
    }

    function statusColor(st) {
        switch (st) {
        case "blocked":
        case "error":
            return Theme.error;
        case "done":
            return Theme.success;
        case "working":
            return Theme.primary;
        case "idle":
            return Theme.surfaceVariantText;
        default:
            return Theme.surfaceText;
        }
    }

    function pillTextColor(st) {
        switch (st) {
        case "blocked":
        case "error":
            return Theme.error;
        case "done":
            return Theme.isLightMode ? Theme.success : Theme.blend(Theme.success, Theme.surfaceText, 0.24);
        case "working":
            return Theme.primary;
        case "idle":
            return Theme.widgetTextColor;
        default:
            return Theme.surfaceText;
        }
    }

    function pillChipBg(st) {
        var tintColor = root.statusColor(st);
        var tintRatio = (st === "blocked" || st === "error") ? 0.24 : (st === "idle" ? 0.04 : Theme.tonalTintAlpha);
        var base = Theme.blend(root.barThemeSurface, tintColor, tintRatio);
        var alpha = (st === "blocked" || st === "error") ? Math.min(0.56, root.barThemeAlpha + 0.10) : root.barThemeAlpha;
        return Theme.withAlpha(base, alpha);
    }

    function pillChipBorder(st) {
        switch (st) {
        case "blocked":
        case "error":
            return Theme.withAlpha(Theme.error, 0.38);
        case "done":
            return Theme.withAlpha(root.pillTextColor("done"), 0.30);
        case "working":
            return Theme.withAlpha(Theme.primary, 0.28);
        default:
            return Theme.withAlpha(Theme.outline, 0.18);
        }
    }

    function statusIcon(st) {
        switch (st) {
        case "blocked":
        case "error":
            return "error";
        case "done":
            return "check_circle";
        case "working":
            return "bolt";
        case "idle":
            return "radio_button_unchecked";
        default:
            return "help";
        }
    }

    function statusLabel(st) {
        switch (st) {
        case "blocked":
            return I18n.trFor("duxHerdrFleet", "Needs you");
        case "error":
            return I18n.trFor("duxHerdrFleet", "Error");
        case "done":
            return I18n.trFor("duxHerdrFleet", "Done");
        case "working":
            return I18n.trFor("duxHerdrFleet", "Working");
        case "idle":
            return I18n.trFor("duxHerdrFleet", "Idle");
        default:
            return I18n.trFor("duxHerdrFleet", "Unknown");
        }
    }

    function kindLabel(kind) {
        switch (kind) {
        case "permission":
            return I18n.trFor("duxHerdrFleet", "permission");
        case "question":
            return I18n.trFor("duxHerdrFleet", "question");
        case "auth":
            return I18n.trFor("duxHerdrFleet", "auth");
        case "error":
            return I18n.trFor("duxHerdrFleet", "error");
        default:
            return "";
        }
    }

    function sectionTitle(group) {
        if (!group)
            return "";
        switch (group.kind) {
        case "pinned":
            return I18n.trFor("duxHerdrFleet", "Pinned");
        case "needs_you":
            return I18n.trFor("duxHerdrFleet", "Needs you");
        case "done":
            return I18n.trFor("duxHerdrFleet", "Done");
        case "working":
            return I18n.trFor("duxHerdrFleet", "Working");
        case "idle":
            return I18n.trFor("duxHerdrFleet", "Idle");
        default:
            return group.label || "";
        }
    }

    readonly property color barIconColor: {
        if ((totals.blocked || 0) > 0)
            return Theme.error;
        if ((totals.working || 0) > 0)
            return Theme.primary;
        if ((totals.done || 0) > 0)
            return Theme.success;
        return Theme.widgetIconColor;
    }

    // Per-state bar items in Herdr priority order: blocked -> done -> working -> idle
    readonly property var pillStateItems: {
        if (pillDisplayMode === "iconOnly")
            return [];
        var blocked = totals.blocked || 0;
        var done = totals.done || 0;
        var working = totals.working || 0;
        var idle = totals.idle || 0;
        var total = totals.agents || 0;

        if (pillDisplayMode === "total") {
            if (total <= 0)
                return [];
            var topSt = blocked > 0 ? "blocked" : (working > 0 ? "working" : (done > 0 ? "done" : "idle"));
            return [{ status: topSt, count: total }];
        }

        var items = [];
        if (blocked > 0)
            items.push({ status: "blocked", count: blocked });
        if (done > 0)
            items.push({ status: "done", count: done });
        if (working > 0)
            items.push({ status: "working", count: working });
        if (pillDisplayMode === "byState" && idle > 0)
            items.push({ status: "idle", count: idle });
        return items;
    }

    readonly property string stateSummaryText: {
        var parts = [];
        if ((totals.blocked || 0) > 0)
            parts.push(I18n.trFor("duxHerdrFleet", "%1 needs you").arg(totals.blocked));
        if ((totals.done || 0) > 0)
            parts.push(I18n.trFor("duxHerdrFleet", "%1 done").arg(totals.done));
        if ((totals.working || 0) > 0)
            parts.push(I18n.trFor("duxHerdrFleet", "%1 working").arg(totals.working));
        if ((totals.idle || 0) > 0 || parts.length === 0)
            parts.push(I18n.trFor("duxHerdrFleet", "%1 idle").arg(totals.idle || 0));
        return parts.join(" · ");
    }

    readonly property string headerSubtitleText: {
        if (!fleet.ok)
            return I18n.trFor("duxHerdrFleet", "herdr-core offline — start `hc`");
        var hostPart = I18n.trFor("duxHerdrFleet", "%1/%2 hosts").arg(totals.machines_reachable || 0).arg(totals.machines_total || 0);
        var spacePart = I18n.trFor("duxHerdrFleet", "%1 spaces").arg(totals.spaces || 0);
        var livePart = sharedStreamLive.value ? I18n.trFor("duxHerdrFleet", "live") : I18n.trFor("duxHerdrFleet", "syncing");
        return root.stateSummaryText + "  ·  " + spacePart + " · " + hostPart + " · " + livePart;
    }

    function agentMatchesFilters(ag, checkStatus) {
        if (!ag)
            return false;
        if (root.selectedMachine !== "all" && ag.machine_id !== root.selectedMachine)
            return false;
        if (checkStatus && root.selectedStatus !== "all" && ag.agent_status !== root.selectedStatus)
            return false;
        var q = root.searchQuery;
        if (!q)
            return true;
        var subText = "";
        var subs = ag.sub_agents || [];
        for (var s = 0; s < subs.length; s++) {
            subText += " " + (subs[s].title || "") + " " + (subs[s].agent || "") + " " + (subs[s].address || "");
        }
        var haystack = [
            ag.title || "",
            ag.detail || "",
            ag.space_name || "",
            ag.tab_name || "",
            ag.agent || "",
            ag.program_name || "",
            ag.address || "",
            ag.msg || "",
            ag.cwd || "",
            ag.machine_id || "",
            ag.machine_label || "",
            ag.agent_status || "",
            ag.status_kind || "",
            (ag.tags || []).join(" "),
            root.statusLabel(ag.agent_status),
            subText
        ].join(" ").toLowerCase();

        var terms = q.split(/\s+/);
        for (var i = 0; i < terms.length; i++) {
            if (terms[i] && haystack.indexOf(terms[i]) < 0)
                return false;
        }
        return true;
    }

    readonly property var scopedStatusCounts: {
        var counts = { blocked: 0, done: 0, working: 0, idle: 0, total: 0 };
        var list = fleet.agents || [];
        for (var i = 0; i < list.length; i++) {
            var ag = list[i];
            if (!root.agentMatchesFilters(ag, false))
                continue;
            var st = counts[ag.agent_status] !== undefined ? ag.agent_status : "idle";
            counts[st] += 1;
            counts.total += 1;
        }
        return counts;
    }

    readonly property var visibleGroups: {
        var rawGroups = root.sortMode === "space" ? (fleet.space_groups || []) : (fleet.priority_groups || []);
        var out = [];
        for (var i = 0; i < rawGroups.length; i++) {
            var g = rawGroups[i];
            if (root.sortMode === "space" && g.kind === "space" && root.selectedMachine !== "all" && g.machine_id !== root.selectedMachine)
                continue;
            var ags = g.agents || [];
            var filtered = [];
            for (var j = 0; j < ags.length; j++) {
                if (root.agentMatchesFilters(ags[j], true))
                    filtered.push(ags[j]);
            }
            if (filtered.length > 0) {
                var topSt = filtered[0].agent_status;
                out.push(Object.assign({}, g, {
                    visibleAgents: filtered,
                    visibleCount: filtered.length,
                    top_status: topSt
                }));
            } else if (root.sortMode === "space" && g.kind === "space" && root.includeEmptySpaces && root.selectedStatus === "all" && !root.searchQuery) {
                out.push(Object.assign({}, g, {
                    visibleAgents: [],
                    visibleCount: 0
                }));
            }
        }
        return out;
    }

    readonly property int matchingAgentCount: {
        var n = 0;
        var gs = root.visibleGroups || [];
        for (var i = 0; i < gs.length; i++)
            n += gs[i].visibleCount || 0;
        return n;
    }

    readonly property var firstMatchingAgent: {
        var gs = root.visibleGroups || [];
        for (var i = 0; i < gs.length; i++) {
            var list = gs[i].visibleAgents || [];
            if (list.length > 0)
                return list[0];
        }
        return null;
    }

    function closePopoutImmediately() {
        if (root.fleetPopout && typeof root.fleetPopout.instantClose === "function") {
            root.fleetPopout.instantClose();
            return;
        }
        root.closePopout();
    }

    function focusAgent(agent) {
        if (!agent || !root.pluginDir)
            return;
        root.closePopoutImmediately();
        root.requestHerdrWindowActivation();
        Quickshell.execDetached([
            "python3",
            root.focusScript,
            "agent",
            agent.address || "",
            agent.pane_id || "",
            agent.space_id || "",
            agent.tab_id || ""
        ]);
        delayedRefreshTimer.restart();
        followUpRefreshTimer.restart();
    }

    function focusSubAgent(subItem) {
        if (!subItem || !root.pluginDir)
            return;
        root.closePopoutImmediately();
        root.requestHerdrWindowActivation();
        if (subItem.has_pane) {
            Quickshell.execDetached(["python3", root.focusScript, "agent", subItem.address || "", subItem.pane_id || ""]);
        } else {
            Quickshell.execDetached(["python3", root.focusScript, "peek", subItem.address || ""]);
        }
        delayedRefreshTimer.restart();
        followUpRefreshTimer.restart();
    }

    function peekTerminal(addr) {
        if (!addr || !root.pluginDir)
            return;
        root.closePopoutImmediately();
        root.requestHerdrWindowActivation();
        Quickshell.execDetached(["python3", root.focusScript, "peek", addr]);
    }

    function keepHeadlessAsPane(addr) {
        if (!addr || !root.pluginDir)
            return;
        root.closePopoutImmediately();
        root.requestHerdrWindowActivation();
        Quickshell.execDetached(["python3", root.focusScript, "keep-pane", addr, "tab"]);
        delayedRefreshTimer.restart();
        followUpRefreshTimer.restart();
    }

    function focusSpaceGroup(group) {
        if (!group || !group.space_id || !root.pluginDir)
            return;
        var ags = group.visibleAgents || group.agents || [];
        var firstAddr = ags.length > 0 ? (ags[0].address || "") : "";
        root.closePopoutImmediately();
        root.requestHerdrWindowActivation();
        Quickshell.execDetached([
            "python3",
            root.focusScript,
            "space",
            group.space_id || "",
            group.machine_id || "local",
            firstAddr
        ]);
        delayedRefreshTimer.restart();
        followUpRefreshTimer.restart();
    }

    function focusHerdrWindow() {
        if (!root.pluginDir)
            return;
        root.closePopoutImmediately();
        root.requestHerdrWindowActivation();
        Quickshell.execDetached(["python3", root.focusScript, "window"]);
    }

    function openHerdrMachineSettings() {
        if (!root.pluginDir)
            return;
        root.closePopoutImmediately();
        root.requestHerdrWindowActivation();
        Quickshell.execDetached(["python3", root.focusScript, "app-cmd", "settings-machines"]);
    }

    // ── IPC Handlers ──
    function isPopoutOpen() {
        if (fleetOpenRequested && Date.now() - fleetOpenRequestedAt >= 1500)
            fleetOpenRequested = false;
        return fleetOpenRequested || !!fleetPopout?.shouldBeVisible;
    }

    function openFromIpc() {
        if (isPopoutOpen())
            return "HERDR_ALREADY_OPEN";
        fleetOpenRequested = true;
        fleetOpenRequestedAt = Date.now();
        triggerPopout();
        return "HERDR_OPENING";
    }

    function closeFromIpc() {
        if (!isPopoutOpen())
            return "HERDR_ALREADY_CLOSED";
        fleetOpenRequested = false;
        closePopout();
        return "HERDR_CLOSED";
    }

    function toggleFromIpc() {
        return isPopoutOpen() ? closeFromIpc() : openFromIpc();
    }

    function refreshFromIpc() {
        root.refreshNow();
        return "HERDR_REFRESH_QUEUED";
    }

    function statusFromIpc() {
        return JSON.stringify(root.totals);
    }

    function focusUrgentFromIpc() {
        if (!root.pluginDir)
            return "HERDR_UNAVAILABLE";
        var agents = root.fleet.agents || [];
        var target = null;
        for (var i = 0; i < agents.length && !target; i++) {
            if (agents[i].agent_status === "blocked")
                target = agents[i];
        }
        for (var j = 0; j < agents.length && !target; j++) {
            if (agents[j].agent_status === "done" && agents[j].unseen)
                target = agents[j];
        }
        for (var k = 0; k < agents.length && !target; k++) {
            if (agents[k].agent_status === "done")
                target = agents[k];
        }
        for (var m = 0; m < agents.length && !target; m++) {
            if (agents[m].agent_status === "working")
                target = agents[m];
        }
        if (!target && agents.length > 0)
            target = agents[0];
        if (target) {
            root.focusAgent(target);
            return "HERDR_FOCUSING_URGENT";
        }
        root.closePopoutImmediately();
        root.requestHerdrWindowActivation();
        Quickshell.execDetached(["python3", root.focusScript, "focus-urgent"]);
        delayedRefreshTimer.restart();
        followUpRefreshTimer.restart();
        return "HERDR_FOCUSING_URGENT";
    }

    function focusWindowFromIpc() {
        root.closePopoutImmediately();
        root.requestHerdrWindowActivation();
        return "HERDR_FOCUSING_WINDOW";
    }

    popoutWidth: Theme.smallBreakpoint
    popoutHeight: Theme.dialogMaxWidth

    // ── Horizontal Bar Pill (Herdr Ram SVG + Bar-Themed Per-State Capsules) ──
    horizontalBarPill: Component {
        Item {
            implicitWidth: hRow.implicitWidth
            implicitHeight: hRow.implicitHeight

            Row {
                id: hRow
                spacing: Theme.spacingXS

                DSVGIcon {
                    source: root.herdrIconPath
                    size: root.iconSize
                    colorOverride: root.barIconColor
                    anchors.verticalCenter: parent.verticalCenter
                }

                Row {
                    spacing: Theme.spacingXXS
                    anchors.verticalCenter: parent.verticalCenter
                    visible: root.pillStateItems.length > 0

                    Repeater {
                        model: root.pillStateItems

                        delegate: Rectangle {
                            id: hPillChip
                            required property var modelData
                            anchors.verticalCenter: parent.verticalCenter
                            radius: Theme.cornerRadiusFull
                            color: root.pillChipBg(hPillChip.modelData.status)
                            border.width: Theme.outlineWidth
                            border.color: root.pillChipBorder(hPillChip.modelData.status)
                            implicitWidth: Math.max(implicitHeight, hCountText.implicitWidth + Theme.spacingXS * 2)
                            implicitHeight: hCountText.implicitHeight + Theme.spacingXXS * 2

                            StyledText {
                                id: hCountText
                                anchors.centerIn: parent
                                text: hPillChip.modelData.count > 99 ? "99+" : hPillChip.modelData.count.toString()
                                color: root.pillTextColor(hPillChip.modelData.status)
                                opacity: hPillChip.modelData.status === "idle" ? 0.80 : 1.0
                                font.pixelSize: root.barLabelSize
                                font.weight: hPillChip.modelData.status === "idle" ? Font.DemiBold : Font.Bold
                            }
                        }
                    }
                }
            }

            MouseArea {
                anchors.fill: parent
                anchors.margins: -Theme.spacingXS
                acceptedButtons: Qt.MiddleButton
                onClicked: mouse => {
                    if (mouse.button === Qt.MiddleButton)
                        root.focusHerdrWindow();
                }
            }
        }
    }

    // ── Vertical Bar Pill (Herdr Ram SVG + Stacked Bar-Themed Per-State Capsules) ──
    verticalBarPill: Component {
        Item {
            implicitWidth: vCol.implicitWidth
            implicitHeight: vCol.implicitHeight

            Column {
                id: vCol
                spacing: Theme.spacingXXS

                DSVGIcon {
                    source: root.herdrIconPath
                    size: root.iconSize
                    colorOverride: root.barIconColor
                    anchors.horizontalCenter: parent.horizontalCenter
                }

                Repeater {
                    model: root.pillStateItems

                    delegate: Rectangle {
                        id: vPillChip
                        required property var modelData
                        anchors.horizontalCenter: parent.horizontalCenter
                        radius: Theme.cornerRadiusFull
                        color: root.pillChipBg(vPillChip.modelData.status)
                        border.width: Theme.outlineWidth
                        border.color: root.pillChipBorder(vPillChip.modelData.status)
                        implicitWidth: Math.max(implicitHeight, vCountText.implicitWidth + Theme.spacingXS * 2)
                        implicitHeight: vCountText.implicitHeight + Theme.spacingXXS

                        StyledText {
                            id: vCountText
                            anchors.centerIn: parent
                            text: vPillChip.modelData.count > 99 ? "99+" : vPillChip.modelData.count.toString()
                            color: root.pillTextColor(vPillChip.modelData.status)
                            opacity: vPillChip.modelData.status === "idle" ? 0.80 : 1.0
                            font.pixelSize: root.barLabelSize
                            font.weight: vPillChip.modelData.status === "idle" ? Font.DemiBold : Font.Bold
                        }
                    }
                }
            }

            MouseArea {
                anchors.fill: parent
                anchors.margins: -Theme.spacingXS
                acceptedButtons: Qt.MiddleButton
                onClicked: mouse => {
                    if (mouse.button === Qt.MiddleButton)
                        root.focusHerdrWindow();
                }
            }
        }
    }

    // ── Popout v2.0 ──
    popoutContent: Component {
        PopoutComponent {
            id: popout
            headerText: I18n.trFor("duxHerdrFleet", "Dux Herdr Fleet")
            detailsText: root.headerSubtitleText

            property string spawnMode: "space"
            property string spawnMachine: "local"
            property int spawnAgentIndex: 0
            property string spawnFolder: "~"
            readonly property string effectiveSpawnMachine: spawnMode === "tab" ? "local" : spawnMachine
            readonly property var spawnAgentPresets: {
                var launch = root.fleet.launch || {};
                var byMachine = launch.agents_by_machine || {};
                var list = byMachine[effectiveSpawnMachine] || launch.agents || [];
                return list;
            }
            onEffectiveSpawnMachineChanged: {
                if (spawnAgentIndex >= spawnAgentPresets.length)
                    spawnAgentIndex = 0;
            }

            onParentPopoutChanged: {
                if (parentPopout)
                    root.fleetPopout = parentPopout;
            }
            Component.onCompleted: {
                if (parentPopout)
                    root.fleetPopout = parentPopout;
                root.refreshNow();
                Qt.callLater(() => searchInput.forceActiveFocus());
            }
            Connections {
                target: popout.parentPopout
                function onOpened() {
                    root.fleetOpenRequested = false;
                    root.confirmKillAddr = "";
                    root.refreshNow();
                    Qt.callLater(() => searchInput.forceActiveFocus());
                }
            }

            Column {
                id: mainColumn
                width: parent.width
                spacing: Theme.spacingS

                // ── 1. Interactive Status Filter Pills in Herdr Priority Order ──
                Flow {
                    width: parent.width
                    spacing: Theme.spacingXS

                    Repeater {
                        model: ["blocked", "done", "working", "idle"]

                        delegate: StyledRect {
                            id: statusPill
                            required property string modelData
                            readonly property bool isSelected: root.selectedStatus === modelData
                            readonly property int statusCount: root.scopedStatusCounts[modelData] || 0
                            readonly property color accentColor: root.statusColor(modelData)

                            height: statusPillRow.implicitHeight + Theme.spacingXS * 2
                            width: statusPillRow.implicitWidth + Theme.spacingS * 2
                            radius: Theme.cornerRadiusFull
                            color: isSelected
                                ? Theme.withAlpha(accentColor, 0.22)
                                : (statusPillMouse.containsMouse ? Theme.surfaceContainerHighest : Theme.surfaceContainer)
                            border.width: isSelected ? Theme.outlineWidth : 0
                            border.color: isSelected ? accentColor : "transparent"
                            opacity: isSelected ? 1.0 : (root.selectedStatus !== "all" ? 0.62 : (statusCount > 0 ? 1.0 : 0.68))

                            Row {
                                id: statusPillRow
                                anchors.centerIn: parent
                                spacing: Theme.spacingXS

                                Rectangle {
                                    width: Math.round(Theme.fontSizeSmall * 0.6)
                                    height: width
                                    radius: Theme.cornerRadiusFull
                                    anchors.verticalCenter: parent.verticalCenter
                                    color: statusPill.modelData === "idle" ? "transparent" : statusPill.accentColor
                                    border.width: statusPill.modelData === "idle" ? Theme.outlineWidth : 0
                                    border.color: statusPill.accentColor
                                }

                                StyledText {
                                    text: statusPill.statusCount + " " + root.statusLabel(statusPill.modelData)
                                    color: statusPill.isSelected
                                        || ((statusPill.modelData === "blocked" || statusPill.modelData === "done") && statusPill.statusCount > 0)
                                        ? statusPill.accentColor
                                        : Theme.surfaceText
                                    font.pixelSize: Theme.fontSizeSmall
                                    font.weight: statusPill.isSelected
                                        || ((statusPill.modelData === "blocked" || statusPill.modelData === "done") && statusPill.statusCount > 0)
                                        ? Font.Bold
                                        : Font.Normal
                                    anchors.verticalCenter: parent.verticalCenter
                                }
                            }

                            MouseArea {
                                id: statusPillMouse
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: sharedSelectedStatus.set(statusPill.isSelected ? "all" : statusPill.modelData)
                            }
                        }
                    }
                }

                // ── 2. Search Bar + Sort Mode + Quick Launch (+) + Open Herdr + Refresh ──
                Row {
                    id: toolbarRow
                    width: parent.width
                    spacing: Theme.spacingXS

                    DSearchField {
                        id: searchInput
                        width: Math.max(
                            Theme.spacingXL * 3,
                            parent.width - sortBtn.width - newBtn.width - openAppBtn.width - refreshBtn.width - Theme.spacingXS * 4
                        )
                        placeholderText: I18n.trFor("duxHerdrFleet", "Search agents, spaces, machines, cwd…")
                        text: sharedSearchQuery.value || ""
                        onTextChanged: {
                            if ((sharedSearchQuery.value || "") !== text)
                                sharedSearchQuery.set(text);
                        }
                        onAccepted: {
                            if (root.firstMatchingAgent) {
                                searchInput.focus = false;
                                if (popout.parentPopout)
                                    root.fleetPopout = popout.parentPopout;
                                root.focusAgent(root.firstMatchingAgent);
                            }
                        }
                    }

                    // Sort toggle: Priority (Herdr Agents) <-> Grouped by space
                    StyledRect {
                        id: sortBtn
                        height: searchInput.height
                        width: sortRow.implicitWidth + Theme.spacingS * 2
                        radius: Theme.cornerRadiusFull
                        color: sortMouse.containsMouse ? Theme.surfaceContainerHighest : Theme.surfaceContainer

                        Row {
                            id: sortRow
                            anchors.centerIn: parent
                            spacing: Theme.spacingXXS

                            DIcon {
                                name: root.sortMode === "space" ? "layers" : "schedule"
                                size: Theme.iconSizeSmall
                                color: Theme.primary
                                anchors.verticalCenter: parent.verticalCenter
                            }

                            StyledText {
                                text: root.sortMode === "space"
                                    ? I18n.trFor("duxHerdrFleet", "Spaces")
                                    : I18n.trFor("duxHerdrFleet", "Priority")
                                font.pixelSize: Theme.fontSizeSmall
                                font.weight: Font.Medium
                                color: Theme.surfaceText
                                anchors.verticalCenter: parent.verticalCenter
                            }
                        }

                        MouseArea {
                            id: sortMouse
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: sharedSortMode.set(root.sortMode === "priority" ? "space" : "priority")
                        }
                    }

                    // Quick Launch (+ New) toggle
                    StyledRect {
                        id: newBtn
                        width: searchInput.height
                        height: searchInput.height
                        radius: Theme.cornerRadiusFull
                        color: root.showNewDrawer
                            ? Theme.primary
                            : (newMouse.containsMouse ? Theme.surfaceContainerHighest : Theme.surfaceContainer)

                        DIcon {
                            anchors.centerIn: parent
                            name: root.showNewDrawer ? "close" : "add"
                            size: Theme.iconSizeSmall
                            color: root.showNewDrawer ? Theme.onPrimary : Theme.surfaceText
                        }

                        MouseArea {
                            id: newMouse
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: root.showNewDrawer = !root.showNewDrawer
                        }
                    }

                    // Open / Focus Herdr Desktop App
                    StyledRect {
                        id: openAppBtn
                        width: searchInput.height
                        height: searchInput.height
                        radius: Theme.cornerRadiusFull
                        color: openAppMouse.containsMouse ? Theme.surfaceContainerHighest : Theme.surfaceContainer

                        DSVGIcon {
                            anchors.centerIn: parent
                            source: root.herdrIconPath
                            size: Theme.iconSizeSmall
                            colorOverride: root.fleet.app_running ? Theme.primary : Theme.surfaceVariantText
                        }

                        MouseArea {
                            id: openAppMouse
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: {
                                searchInput.focus = false;
                                if (popout.parentPopout)
                                    root.fleetPopout = popout.parentPopout;
                                root.focusHerdrWindow();
                            }
                        }
                    }

                    // Manual Refresh
                    StyledRect {
                        id: refreshBtn
                        width: searchInput.height
                        height: searchInput.height
                        radius: Theme.cornerRadiusFull
                        color: refreshMouse.containsMouse ? Theme.surfaceContainerHighest : Theme.surfaceContainer

                        DIcon {
                            anchors.centerIn: parent
                            name: sharedRefreshing.value ? "sync" : "refresh"
                            size: Theme.iconSizeSmall
                            color: sharedRefreshing.value ? Theme.primary : Theme.surfaceText
                        }

                        MouseArea {
                            id: refreshMouse
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: root.refreshNow()
                        }
                    }
                }

                // ── 3. Collapsible Quick-Launch Drawer (`+ New`) ──
                StyledRect {
                    id: newDrawer
                    visible: root.showNewDrawer
                    width: parent.width
                    height: visible ? (newDrawerCol.implicitHeight + Theme.spacingM * 2) : 0
                    radius: Theme.cornerRadius
                    color: Theme.surfaceContainerHigh
                    border.width: Theme.outlineWidth
                    border.color: Theme.withAlpha(Theme.primary, 0.35)

                    Column {
                        id: newDrawerCol
                        anchors.left: parent.left
                        anchors.right: parent.right
                        anchors.top: parent.top
                        anchors.margins: Theme.spacingM
                        spacing: Theme.spacingS

                        Row {
                            width: parent.width
                            spacing: Theme.spacingXS

                            StyledText {
                                text: I18n.trFor("duxHerdrFleet", "Launch in:")
                                font.pixelSize: Theme.fontSizeSmall
                                font.weight: Font.Medium
                                color: Theme.surfaceVariantText
                                anchors.verticalCenter: parent.verticalCenter
                            }

                            Repeater {
                                model: [
                                    { id: "space", label: I18n.trFor("duxHerdrFleet", "New space") },
                                    { id: "tab", label: I18n.trFor("duxHerdrFleet", "New tab") },
                                    { id: "bg", label: I18n.trFor("duxHerdrFleet", "Background (hc)") }
                                ]

                                delegate: StyledRect {
                                    required property var modelData
                                    readonly property bool activeMode: popout.spawnMode === modelData.id
                                    height: modeLbl.implicitHeight + Theme.spacingXXS * 2
                                    width: modeLbl.implicitWidth + Theme.spacingS * 2
                                    radius: Theme.cornerRadiusFull
                                    color: activeMode ? Theme.primary : Theme.surfaceContainer

                                    StyledText {
                                        id: modeLbl
                                        anchors.centerIn: parent
                                        text: modelData.label
                                        font.pixelSize: Theme.fontSizeSmall
                                        color: activeMode ? Theme.onPrimary : Theme.surfaceText
                                    }

                                    MouseArea {
                                        anchors.fill: parent
                                        cursorShape: Qt.PointingHandCursor
                                        onClicked: popout.spawnMode = modelData.id
                                    }
                                }
                            }
                        }

                        Flow {
                            visible: ((root.fleet.launch && root.fleet.launch.machines) || []).length > 1 && popout.spawnMode !== "tab"
                            width: parent.width
                            spacing: Theme.spacingXS

                            Repeater {
                                model: (root.fleet.launch && root.fleet.launch.machines) || ["local"]

                                delegate: StyledRect {
                                    required property string modelData
                                    readonly property bool activeHost: popout.spawnMachine === modelData
                                    height: hostLbl.implicitHeight + Theme.spacingXXS * 2
                                    width: hostLbl.implicitWidth + Theme.spacingS * 2
                                    radius: Theme.cornerRadiusFull
                                    color: activeHost ? Theme.withAlpha(Theme.primary, 0.22) : Theme.surfaceContainer
                                    border.width: activeHost ? Theme.outlineWidth : 0
                                    border.color: activeHost ? Theme.primary : "transparent"

                                    StyledText {
                                        id: hostLbl
                                        anchors.centerIn: parent
                                        text: modelData
                                        font.pixelSize: Theme.fontSizeSmall
                                        color: activeHost ? Theme.primary : Theme.surfaceText
                                    }

                                    MouseArea {
                                        anchors.fill: parent
                                        cursorShape: Qt.PointingHandCursor
                                        onClicked: popout.spawnMachine = modelData
                                    }
                                }
                            }
                        }

                        Flow {
                            width: parent.width
                            spacing: Theme.spacingXS

                            Repeater {
                                model: popout.spawnAgentPresets

                                delegate: StyledRect {
                                    required property var modelData
                                    required property int index
                                    readonly property bool activeAg: popout.spawnAgentIndex === index
                                    height: agPresetLbl.implicitHeight + Theme.spacingXXS * 2
                                    width: agPresetLbl.implicitWidth + Theme.spacingS * 2
                                    radius: Theme.cornerRadiusFull
                                    color: activeAg ? Theme.primary : Theme.surfaceContainer

                                    StyledText {
                                        id: agPresetLbl
                                        anchors.centerIn: parent
                                        text: modelData.label || modelData.key
                                        font.pixelSize: Theme.fontSizeSmall
                                        color: activeAg ? Theme.onPrimary : Theme.surfaceText
                                    }

                                    MouseArea {
                                        anchors.fill: parent
                                        cursorShape: Qt.PointingHandCursor
                                        onClicked: popout.spawnAgentIndex = index
                                    }
                                }
                            }
                        }

                        Row {
                            width: parent.width
                            spacing: Theme.spacingXS

                            DTextField {
                                id: folderInput
                                width: Math.round((parent.width - launchConfirmBtn.width - Theme.spacingXS * 2) * 0.42)
                                fieldHeight: launchConfirmBtn.height
                                cornerRadius: Theme.cornerRadiusSmall
                                backgroundColor: Theme.surfaceContainer
                                placeholderText: "~"
                                text: popout.spawnFolder
                                font.pixelSize: Theme.fontSizeSmall
                                onTextEdited: popout.spawnFolder = text
                            }

                            DTextField {
                                id: taskInput
                                width: parent.width - Math.round((parent.width - launchConfirmBtn.width - Theme.spacingXS * 2) * 0.42) - launchConfirmBtn.width - Theme.spacingXS * 2
                                fieldHeight: launchConfirmBtn.height
                                cornerRadius: Theme.cornerRadiusSmall
                                backgroundColor: Theme.surfaceContainer
                                placeholderText: I18n.trFor("duxHerdrFleet", "Optional name or prompt…")
                                font.pixelSize: Theme.fontSizeSmall
                                onAccepted: launchConfirmMouse.triggerLaunch()
                            }

                            StyledRect {
                                id: launchConfirmBtn
                                height: launchConfirmLbl.implicitHeight + Theme.spacingS * 2
                                width: launchConfirmLbl.implicitWidth + Theme.spacingM * 2
                                radius: Theme.cornerRadiusSmall
                                color: Theme.primary

                                StyledText {
                                    id: launchConfirmLbl
                                    anchors.centerIn: parent
                                    text: I18n.trFor("duxHerdrFleet", "Start")
                                    font.pixelSize: Theme.fontSizeSmall
                                    font.weight: Font.Bold
                                    color: Theme.onPrimary
                                }

                                MouseArea {
                                    id: launchConfirmMouse
                                    anchors.fill: parent
                                    cursorShape: Qt.PointingHandCursor
                                    function triggerLaunch() {
                                        var presets = popout.spawnAgentPresets || [];
                                        var idx = (popout.spawnAgentIndex >= 0 && popout.spawnAgentIndex < presets.length) ? popout.spawnAgentIndex : 0;
                                        var chosen = presets.length > 0 ? presets[idx] : { argv: [] };
                                        var argvList = chosen.argv || [];
                                        var inputText = taskInput.text.trim();
                                        taskInput.text = "";
                                        if (popout.parentPopout)
                                            root.fleetPopout = popout.parentPopout;
                                        root.spawnNew(
                                            popout.spawnMode,
                                            popout.effectiveSpawnMachine,
                                            argvList,
                                            popout.spawnFolder,
                                            argvList.length === 0 ? inputText : "",
                                            argvList.length > 0 ? inputText : ""
                                        );
                                    }
                                    onClicked: triggerLaunch()
                                }
                            }
                        }
                    }
                }

                // ── 4. Machine Filter Chips ──
                Flow {
                    visible: root.machines.length > 1
                    width: parent.width
                    spacing: Theme.spacingXS

                    StyledRect {
                        height: allChipLbl.implicitHeight + Theme.spacingXS * 2
                        width: allChipLbl.implicitWidth + Theme.spacingM * 2
                        radius: Theme.cornerRadiusFull
                        color: root.selectedMachine === "all"
                            ? Theme.primary
                            : (allChipMouse.containsMouse ? Theme.surfaceContainerHighest : Theme.surfaceContainer)

                        StyledText {
                            id: allChipLbl
                            anchors.centerIn: parent
                            text: I18n.trFor("duxHerdrFleet", "All")
                            font.pixelSize: Theme.fontSizeSmall
                            font.weight: root.selectedMachine === "all" ? Font.Medium : Font.Normal
                            color: root.selectedMachine === "all" ? Theme.onPrimary : Theme.surfaceText
                        }

                        MouseArea {
                            id: allChipMouse
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: sharedSelectedMachine.set("all")
                        }
                    }

                    Repeater {
                        model: root.machines

                        delegate: StyledRect {
                            id: mChip
                            required property var modelData
                            readonly property bool isSelected: root.selectedMachine === modelData.id
                            readonly property int mBlocked: (modelData.counts && modelData.counts.blocked) || 0
                            readonly property int mDone: (modelData.counts && modelData.counts.done) || 0
                            readonly property int mWorking: (modelData.counts && modelData.counts.working) || 0
                            readonly property int mIdle: (modelData.counts && modelData.counts.idle) || 0

                            height: mChipRow.implicitHeight + Theme.spacingXS * 2
                            width: mChipRow.implicitWidth + Theme.spacingM * 2
                            radius: Theme.cornerRadiusFull
                            color: isSelected
                                ? Theme.primary
                                : (mChipMouse.containsMouse ? Theme.surfaceContainerHighest : Theme.surfaceContainer)
                            opacity: modelData.reachable ? 1.0 : 0.6

                            Row {
                                id: mChipRow
                                anchors.centerIn: parent
                                spacing: Theme.spacingXS

                                Rectangle {
                                    width: Math.round(Theme.fontSizeSmall * 0.58)
                                    height: width
                                    radius: Theme.cornerRadiusFull
                                    anchors.verticalCenter: parent.verticalCenter
                                    color: !mChip.modelData.reachable
                                        ? Theme.error
                                        : (mChip.mBlocked > 0
                                            ? Theme.error
                                            : (mChip.mDone > 0
                                                ? Theme.success
                                                : (mChip.mWorking > 0 ? Theme.primary : Theme.outline)))
                                }

                                StyledText {
                                    text: {
                                        var name = mChip.modelData.short_label || mChip.modelData.id;
                                        if (!mChip.modelData.reachable)
                                            return name + " (" + I18n.trFor("duxHerdrFleet", "offline") + ")";
                                        var active = mChip.mBlocked + mChip.mDone + mChip.mWorking;
                                        if (active > 0)
                                            return name + " (" + active + "/" + (active + mChip.mIdle) + ")";
                                        return name + " (" + mChip.mIdle + ")";
                                    }
                                    font.pixelSize: Theme.fontSizeSmall
                                    font.weight: mChip.isSelected ? Font.Medium : Font.Normal
                                    color: mChip.isSelected ? Theme.onPrimary : Theme.surfaceText
                                    anchors.verticalCenter: parent.verticalCenter
                                }
                            }

                            MouseArea {
                                id: mChipMouse
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: {
                                    if (mChip.modelData.needs_login) {
                                        root.openHerdrMachineSettings();
                                        return;
                                    }
                                    sharedSelectedMachine.set(mChip.isSelected ? "all" : mChip.modelData.id);
                                }
                            }
                        }
                    }
                }

                // ── 5. Main Scrollable Agent Fleet ──
                DFlickable {
                    id: fleetFlick
                    width: parent.width
                    height: Math.min(Theme.menuMaxHeight, Math.max(Theme.listItemHeight * 3, fleetListCol.implicitHeight))
                    contentWidth: width
                    contentHeight: fleetListCol.implicitHeight
                    clip: true
                    boundsBehavior: Flickable.StopAtBounds

                    Column {
                        id: fleetListCol
                        width: parent.width
                        spacing: Theme.spacingS

                        StyledText {
                            width: parent.width
                            visible: (root.totals.agents || 0) === 0 && !sharedRefreshing.value && !root.hasActiveFilter
                            text: I18n.trFor("duxHerdrFleet", "No active agents reporting status yet. Start an agent with `+` or open Herdr.")
                            color: Theme.surfaceVariantText
                            font.pixelSize: Theme.fontSizeSmall
                            wrapMode: Text.WordWrap
                        }

                        StyledText {
                            width: parent.width
                            visible: root.hasActiveFilter && root.matchingAgentCount === 0
                            text: root.searchQuery.length > 0
                                ? I18n.trFor("duxHerdrFleet", "No agents match \"%1\"").arg(sharedSearchQuery.value || "")
                                : I18n.trFor("duxHerdrFleet", "No matching agents in this filter")
                            color: Theme.surfaceVariantText
                            font.pixelSize: Theme.fontSizeSmall
                        }

                        Repeater {
                            model: root.visibleGroups

                            delegate: Column {
                                id: groupBlock
                                required property var modelData
                                readonly property bool isFolded: root.isGroupFolded(modelData.id)
                                readonly property bool isSpaceGroup: modelData.kind === "space"
                                width: fleetListCol.width
                                spacing: Theme.spacingXXS

                                StyledRect {
                                    width: parent.width
                                    height: groupHdrRow.implicitHeight + Theme.spacingXS * 2
                                    radius: Theme.cornerRadiusSmall
                                    color: groupHdrMouse.containsMouse ? Theme.surfaceContainerHighest : "transparent"

                                    Row {
                                        id: groupHdrRow
                                        anchors.left: parent.left
                                        anchors.right: parent.right
                                        anchors.verticalCenter: parent.verticalCenter
                                        anchors.leftMargin: Theme.spacingXS
                                        anchors.rightMargin: Theme.spacingXS
                                        spacing: Theme.spacingXS

                                        DIcon {
                                            id: groupChevron
                                            name: groupBlock.isFolded ? "chevron_right" : "expand_more"
                                            size: Theme.iconSizeSmall
                                            color: Theme.surfaceVariantText
                                            anchors.verticalCenter: parent.verticalCenter
                                        }

                                        DIcon {
                                            visible: groupBlock.isSpaceGroup || groupBlock.modelData.kind === "pinned"
                                            name: groupBlock.modelData.kind === "pinned"
                                                ? "push_pin"
                                                : (groupBlock.modelData.active ? "folder_open" : "folder")
                                            size: Theme.iconSizeSmall
                                            color: groupBlock.modelData.active ? Theme.primary : Theme.surfaceVariantText
                                            anchors.verticalCenter: parent.verticalCenter
                                        }

                                        StyledText {
                                            text: root.sectionTitle(groupBlock.modelData)
                                            font.pixelSize: Theme.fontSizeSmall
                                            font.weight: Font.Bold
                                            color: groupBlock.isSpaceGroup
                                                ? (groupBlock.modelData.active ? Theme.primary : Theme.surfaceText)
                                                : (groupBlock.modelData.status
                                                    ? root.statusColor(groupBlock.modelData.status)
                                                    : Theme.surfaceVariantText)
                                            anchors.verticalCenter: parent.verticalCenter
                                        }

                                        StyledRect {
                                            visible: !!(groupBlock.isSpaceGroup && groupBlock.modelData.machine_short)
                                            height: spHostLbl.implicitHeight + Theme.spacingXXS
                                            width: spHostLbl.implicitWidth + Theme.spacingS
                                            radius: Theme.cornerRadiusXS
                                            color: Theme.surfaceContainer
                                            anchors.verticalCenter: parent.verticalCenter

                                            StyledText {
                                                id: spHostLbl
                                                anchors.centerIn: parent
                                                text: groupBlock.modelData.machine_short || ""
                                                font.pixelSize: Theme.fontSizeSmall
                                                color: Theme.surfaceVariantText
                                            }
                                        }

                                        StyledText {
                                            text: (groupBlock.modelData.visibleCount || 0).toString()
                                            font.pixelSize: Theme.fontSizeSmall
                                            color: Theme.surfaceVariantText
                                            anchors.verticalCenter: parent.verticalCenter
                                        }

                                        Rectangle {
                                            visible: groupBlock.isFolded && groupBlock.modelData.top_status !== "idle"
                                            width: Math.round(Theme.fontSizeSmall * 0.58)
                                            height: width
                                            radius: Theme.cornerRadiusFull
                                            color: root.statusColor(groupBlock.modelData.top_status)
                                            anchors.verticalCenter: parent.verticalCenter
                                        }
                                    }

                                    MouseArea {
                                        id: groupHdrMouse
                                        anchors.fill: parent
                                        hoverEnabled: true
                                        cursorShape: Qt.PointingHandCursor
                                        onClicked: mouse => {
                                            if (groupBlock.isSpaceGroup && mouse.x > groupChevron.width + Theme.spacingM) {
                                                searchInput.focus = false;
                                                if (popout.parentPopout)
                                                    root.fleetPopout = popout.parentPopout;
                                                root.focusSpaceGroup(groupBlock.modelData);
                                            } else {
                                                root.toggleGroupFold(groupBlock.modelData.id);
                                            }
                                        }
                                    }
                                }

                                Repeater {
                                    model: groupBlock.isFolded ? [] : (groupBlock.modelData.visibleAgents || [])

                                    delegate: Column {
                                        id: agentEntry
                                        required property var modelData
                                        readonly property bool isExpanded: root.expandedAddr === modelData.address
                                        readonly property bool kidsFolded: root.isParentFolded(modelData.address)
                                        readonly property bool isBlocked: modelData.agent_status === "blocked"
                                        readonly property bool isDone: modelData.agent_status === "done"
                                        readonly property bool isIdle: modelData.agent_status === "idle" && !modelData.focused
                                        width: groupBlock.width
                                        spacing: Theme.spacingXXS

                                        StyledRect {
                                            id: agentCard
                                            width: parent.width
                                            height: cardInnerCol.implicitHeight + Theme.spacingXS * 2
                                            radius: Theme.cornerRadiusSmall
                                            color: agentEntry.isExpanded
                                                ? Theme.surfaceContainerHigh
                                                : (agentEntry.modelData.focused
                                                    ? Theme.withAlpha(Theme.primary, 0.14)
                                                    : (rowMainMouse.containsMouse ? Theme.surfaceContainerHighest : Theme.surfaceContainer))
                                            border.width: (agentEntry.isBlocked || agentEntry.isExpanded) ? Theme.outlineWidth : 0
                                            border.color: agentEntry.isBlocked
                                                ? Theme.error
                                                : (agentEntry.isExpanded ? Theme.withAlpha(Theme.primary, 0.5) : "transparent")

                                            Rectangle {
                                                visible: agentEntry.isBlocked || (agentEntry.isDone && agentEntry.modelData.unseen)
                                                width: Theme.spacingXXS
                                                anchors.left: parent.left
                                                anchors.top: parent.top
                                                anchors.bottom: parent.bottom
                                                anchors.topMargin: Theme.spacingXS
                                                anchors.bottomMargin: Theme.spacingXS
                                                radius: Theme.cornerRadiusFull
                                                color: root.statusColor(agentEntry.modelData.agent_status)
                                            }

                                            MouseArea {
                                                id: rowMainMouse
                                                anchors.left: parent.left
                                                anchors.right: parent.right
                                                anchors.top: parent.top
                                                height: topAgentInfoCol.implicitHeight + Theme.spacingXS * 2
                                                hoverEnabled: true
                                                acceptedButtons: Qt.LeftButton | Qt.RightButton
                                                cursorShape: Qt.PointingHandCursor
                                                onClicked: mouse => {
                                                    if (mouse.button === Qt.RightButton) {
                                                        root.toggleExpanded(agentEntry.modelData.address);
                                                        return;
                                                    }
                                                    searchInput.focus = false;
                                                    if (popout.parentPopout)
                                                        root.fleetPopout = popout.parentPopout;
                                                    root.focusAgent(agentEntry.modelData);
                                                }
                                            }

                                            Column {
                                                id: cardInnerCol
                                                anchors.left: parent.left
                                                anchors.right: parent.right
                                                anchors.top: parent.top
                                                anchors.margins: Theme.spacingXS
                                                anchors.leftMargin: Theme.spacingS
                                                anchors.rightMargin: Theme.spacingS
                                                spacing: Theme.spacingXS

                                                Column {
                                                    id: topAgentInfoCol
                                                    width: parent.width
                                                    spacing: Theme.spacingXXS

                                                    Row {
                                                        id: primaryRow
                                                        width: parent.width
                                                        spacing: Theme.spacingXS

                                                        Item {
                                                            id: stGlyphBox
                                                            width: Theme.iconSizeSmall
                                                            height: Theme.iconSizeSmall
                                                            anchors.verticalCenter: parent.verticalCenter

                                                            DIcon {
                                                                visible: agentEntry.modelData.agent_status === "blocked" || agentEntry.modelData.agent_status === "working"
                                                                anchors.centerIn: parent
                                                                name: root.statusIcon(agentEntry.modelData.agent_status)
                                                                size: Theme.iconSizeSmall
                                                                color: root.statusColor(agentEntry.modelData.agent_status)
                                                            }

                                                            Rectangle {
                                                                visible: agentEntry.modelData.agent_status === "done" || agentEntry.modelData.agent_status === "idle"
                                                                anchors.centerIn: parent
                                                                width: Math.round(Theme.fontSizeSmall * 0.62)
                                                                height: width
                                                                radius: Theme.cornerRadiusFull
                                                                color: agentEntry.modelData.agent_status === "done"
                                                                    ? Theme.success
                                                                    : "transparent"
                                                                border.width: agentEntry.modelData.agent_status === "idle" ? Theme.outlineWidth : 0
                                                                border.color: Theme.surfaceVariantText
                                                            }
                                                        }

                                                        StyledRect {
                                                            id: agChip
                                                            height: agChipLbl.implicitHeight + Theme.spacingXXS
                                                            width: agChipLbl.implicitWidth + Theme.spacingS
                                                            radius: Theme.cornerRadiusXS
                                                            color: Theme.withAlpha(root.statusColor(agentEntry.modelData.agent_status), agentEntry.isIdle ? 0.10 : 0.18)
                                                            anchors.verticalCenter: parent.verticalCenter

                                                            StyledText {
                                                                id: agChipLbl
                                                                anchors.centerIn: parent
                                                                text: agentEntry.modelData.agent || "agent"
                                                                font.pixelSize: Theme.fontSizeSmall
                                                                font.weight: Font.Medium
                                                                color: agentEntry.isIdle
                                                                    ? Theme.surfaceVariantText
                                                                    : root.statusColor(agentEntry.modelData.agent_status)
                                                            }
                                                        }

                                                        StyledText {
                                                            width: Math.max(
                                                                Theme.spacingXL * 2,
                                                                primaryRow.width
                                                                    - stGlyphBox.width
                                                                    - agChip.width
                                                                    - trailingMetaRow.implicitWidth
                                                                    - primaryRow.spacing * 3
                                                            )
                                                            elide: Text.ElideRight
                                                            maximumLineCount: 1
                                                            wrapMode: Text.NoWrap
                                                            text: groupBlock.isSpaceGroup
                                                                ? (agentEntry.modelData.space_view_title || agentEntry.modelData.title)
                                                                : (agentEntry.modelData.title || agentEntry.modelData.agent)
                                                            font.pixelSize: Theme.fontSizeSmall
                                                            font.weight: (agentEntry.isBlocked || agentEntry.isDone) ? Font.Bold : Font.Medium
                                                            color: agentEntry.isIdle ? Theme.surfaceVariantText : Theme.surfaceText
                                                            anchors.verticalCenter: parent.verticalCenter
                                                        }

                                                        Row {
                                                            id: trailingMetaRow
                                                            spacing: Theme.spacingXS
                                                            anchors.verticalCenter: parent.verticalCenter

                                                            StyledRect {
                                                                visible: root.kindLabel(agentEntry.modelData.status_kind).length > 0
                                                                height: kindBadgeText.implicitHeight + Theme.spacingXXS
                                                                width: kindBadgeText.implicitWidth + Theme.spacingXS * 2
                                                                radius: Theme.cornerRadiusXS
                                                                color: Theme.withAlpha(Theme.error, 0.2)
                                                                anchors.verticalCenter: parent.verticalCenter

                                                                StyledText {
                                                                    id: kindBadgeText
                                                                    anchors.centerIn: parent
                                                                    text: root.kindLabel(agentEntry.modelData.status_kind)
                                                                    font.pixelSize: Theme.fontSizeSmall
                                                                    font.weight: Font.Bold
                                                                    color: Theme.error
                                                                }
                                                            }

                                                            StyledText {
                                                                visible: !!agentEntry.modelData.machine_short && !groupBlock.isSpaceGroup
                                                                text: agentEntry.modelData.machine_short || ""
                                                                font.pixelSize: Theme.fontSizeSmall
                                                                color: Theme.surfaceVariantText
                                                                anchors.verticalCenter: parent.verticalCenter
                                                            }

                                                            StyledRect {
                                                                visible: (agentEntry.modelData.sub_count || 0) > 0
                                                                height: subFoldRow.implicitHeight + Theme.spacingXXS
                                                                width: subFoldRow.implicitWidth + Theme.spacingXS * 2
                                                                radius: Theme.cornerRadiusXS
                                                                color: subFoldMouse.containsMouse ? Theme.surfaceContainerHighest : "transparent"
                                                                anchors.verticalCenter: parent.verticalCenter

                                                                Row {
                                                                    id: subFoldRow
                                                                    anchors.centerIn: parent
                                                                    spacing: Theme.spacingXXS

                                                                    DIcon {
                                                                        name: agentEntry.kidsFolded ? "chevron_right" : "expand_more"
                                                                        size: Theme.iconSizeSmall
                                                                        color: agentEntry.kidsFolded && agentEntry.modelData.sub_top_status
                                                                            ? root.statusColor(agentEntry.modelData.sub_top_status)
                                                                            : Theme.surfaceVariantText
                                                                        anchors.verticalCenter: parent.verticalCenter
                                                                    }

                                                                    StyledText {
                                                                        text: (agentEntry.modelData.sub_count || 0).toString()
                                                                        font.pixelSize: Theme.fontSizeSmall
                                                                        color: Theme.surfaceVariantText
                                                                        anchors.verticalCenter: parent.verticalCenter
                                                                    }
                                                                }

                                                                MouseArea {
                                                                    id: subFoldMouse
                                                                    anchors.fill: parent
                                                                    hoverEnabled: true
                                                                    cursorShape: Qt.PointingHandCursor
                                                                    onClicked: root.toggleParentFold(agentEntry.modelData.address)
                                                                }
                                                            }

                                                            StyledRect {
                                                                visible: rowMainMouse.containsMouse || pinHoverMouse.containsMouse || !!agentEntry.modelData.pinned
                                                                width: Theme.iconSizeSmall + Theme.spacingXS
                                                                height: width
                                                                radius: Theme.cornerRadiusXS
                                                                color: pinHoverMouse.containsMouse ? Theme.surfaceContainerHighest : "transparent"
                                                                anchors.verticalCenter: parent.verticalCenter

                                                                DIcon {
                                                                    anchors.centerIn: parent
                                                                    name: "push_pin"
                                                                    filled: !!agentEntry.modelData.pinned
                                                                    size: Theme.iconSizeSmall
                                                                    color: agentEntry.modelData.pinned ? Theme.primary : Theme.surfaceVariantText
                                                                }

                                                                MouseArea {
                                                                    id: pinHoverMouse
                                                                    anchors.fill: parent
                                                                    hoverEnabled: true
                                                                    cursorShape: Qt.PointingHandCursor
                                                                    onClicked: root.togglePin(agentEntry.modelData.address, !!agentEntry.modelData.pinned)
                                                                }
                                                            }

                                                            StyledText {
                                                                visible: !rowMainMouse.containsMouse && !pinHoverMouse.containsMouse && !agentEntry.modelData.pinned
                                                                text: agentEntry.modelData.duration || ""
                                                                font.pixelSize: Theme.fontSizeSmall
                                                                color: Theme.surfaceVariantText
                                                                anchors.verticalCenter: parent.verticalCenter
                                                            }

                                                            StyledRect {
                                                                width: Theme.iconSizeSmall + Theme.spacingXS
                                                                height: width
                                                                radius: Theme.cornerRadiusXS
                                                                color: agentEntry.isExpanded
                                                                    ? Theme.withAlpha(Theme.primary, 0.22)
                                                                    : (triageBtnMouse.containsMouse ? Theme.surfaceContainerHighest : "transparent")
                                                                anchors.verticalCenter: parent.verticalCenter

                                                                DIcon {
                                                                    anchors.centerIn: parent
                                                                    name: agentEntry.isExpanded ? "expand_less" : "terminal"
                                                                    size: Theme.iconSizeSmall
                                                                    color: agentEntry.isExpanded ? Theme.primary : Theme.surfaceVariantText
                                                                }

                                                                MouseArea {
                                                                    id: triageBtnMouse
                                                                    anchors.fill: parent
                                                                    hoverEnabled: true
                                                                    cursorShape: Qt.PointingHandCursor
                                                                    onClicked: root.toggleExpanded(agentEntry.modelData.address)
                                                                }
                                                            }
                                                        }
                                                    }

                                                    Row {
                                                        visible: (!!agentEntry.modelData.msg && (!agentEntry.isIdle || agentEntry.isExpanded))
                                                            || (agentEntry.modelData.progress !== null && agentEntry.modelData.progress !== undefined)
                                                        width: parent.width
                                                        spacing: Theme.spacingS

                                                        StyledText {
                                                            visible: !!agentEntry.modelData.msg
                                                            width: (agentEntry.modelData.progress !== null && agentEntry.modelData.progress !== undefined)
                                                                ? (parent.width - progBarBox.width - Theme.spacingS)
                                                                : parent.width
                                                            elide: Text.ElideRight
                                                            text: agentEntry.modelData.msg || ""
                                                            font.pixelSize: Theme.fontSizeSmall
                                                            color: Theme.surfaceVariantText
                                                            anchors.verticalCenter: parent.verticalCenter
                                                        }

                                                        Row {
                                                            id: progBarBox
                                                            visible: agentEntry.modelData.progress !== null && agentEntry.modelData.progress !== undefined
                                                            spacing: Theme.spacingXXS
                                                            anchors.verticalCenter: parent.verticalCenter

                                                            Rectangle {
                                                                width: Theme.spacingXL * 2
                                                                height: Theme.spacingXS
                                                                radius: Theme.cornerRadiusFull
                                                                color: Theme.surfaceContainerHighest
                                                                anchors.verticalCenter: parent.verticalCenter

                                                                Rectangle {
                                                                    width: parent.width * Math.max(0, Math.min(100, Number(agentEntry.modelData.progress || 0))) / 100
                                                                    height: parent.height
                                                                    radius: Theme.cornerRadiusFull
                                                                    color: root.statusColor(agentEntry.modelData.agent_status)
                                                                }
                                                            }

                                                            StyledText {
                                                                text: (agentEntry.modelData.progress || 0) + "%"
                                                                font.pixelSize: Theme.fontSizeSmall
                                                                color: Theme.surfaceVariantText
                                                                anchors.verticalCenter: parent.verticalCenter
                                                            }
                                                        }
                                                    }
                                                }

                                                // ── Inline Triage Drawer (`hc read`, `hc send`, `interrupt`, `peek`, `kill`) ──
                                                Column {
                                                    visible: agentEntry.isExpanded
                                                    width: parent.width
                                                    spacing: Theme.spacingXS

                                                    Row {
                                                        width: parent.width
                                                        spacing: Theme.spacingXS

                                                        StyledText {
                                                            width: parent.width - previewReloadBtn.width - Theme.spacingXS
                                                            elide: Text.ElideMiddle
                                                            text: {
                                                                var meta = [agentEntry.modelData.address];
                                                                if (agentEntry.modelData.cwd)
                                                                    meta.push(agentEntry.modelData.cwd);
                                                                if (agentEntry.modelData.turn)
                                                                    meta.push(I18n.trFor("duxHerdrFleet", "turn %1").arg(agentEntry.modelData.turn));
                                                                if ((agentEntry.modelData.tags || []).length > 0)
                                                                    meta.push(agentEntry.modelData.tags.join(" · "));
                                                                return meta.join("  ·  ");
                                                            }
                                                            font.pixelSize: Theme.fontSizeSmall
                                                            color: Theme.surfaceVariantText
                                                            anchors.verticalCenter: parent.verticalCenter
                                                        }

                                                        StyledRect {
                                                            id: previewReloadBtn
                                                            width: Theme.iconSizeSmall + Theme.spacingXS
                                                            height: width
                                                            radius: Theme.cornerRadiusXS
                                                            color: previewReloadMouse.containsMouse ? Theme.surfaceContainerHighest : "transparent"

                                                            DIcon {
                                                                anchors.centerIn: parent
                                                                name: "refresh"
                                                                size: Theme.iconSizeSmall
                                                                color: root.previewLoading ? Theme.primary : Theme.surfaceVariantText
                                                            }

                                                            MouseArea {
                                                                id: previewReloadMouse
                                                                anchors.fill: parent
                                                                hoverEnabled: true
                                                                cursorShape: Qt.PointingHandCursor
                                                                onClicked: root.readTerminalPreview(agentEntry.modelData.address)
                                                            }
                                                        }
                                                    }

                                                    StyledRect {
                                                        width: parent.width
                                                        height: Math.min(Theme.listItemHeight * 3, Math.max(Theme.listItemHeight, termPreviewText.implicitHeight + Theme.spacingS * 2))
                                                        radius: Theme.cornerRadiusSmall
                                                        color: Theme.surface
                                                        border.width: Theme.outlineWidth
                                                        border.color: Theme.withAlpha(Theme.outline, 0.35)
                                                        clip: true

                                                        DFlickable {
                                                            anchors.fill: parent
                                                            anchors.margins: Theme.spacingS
                                                            contentWidth: width
                                                            contentHeight: termPreviewText.implicitHeight
                                                            clip: true

                                                            StyledText {
                                                                id: termPreviewText
                                                                width: parent.width
                                                                text: root.previewLoading && !root.previewText
                                                                    ? I18n.trFor("duxHerdrFleet", "Reading terminal screen…")
                                                                    : (root.previewText || I18n.trFor("duxHerdrFleet", "(Empty terminal screen)"))
                                                                font.family: Theme.monoFontFamily
                                                                font.pixelSize: Theme.fontSizeSmall
                                                                color: Theme.surfaceText
                                                                wrapMode: Text.WrapAnywhere
                                                            }
                                                        }
                                                    }

                                                    Row {
                                                        width: parent.width
                                                        spacing: Theme.spacingXS

                                                        DTextField {
                                                            id: replyInput
                                                            width: parent.width - replySendBtn.width - Theme.spacingXS
                                                            fieldHeight: replySendBtn.height
                                                            cornerRadius: Theme.cornerRadiusSmall
                                                            backgroundColor: Theme.surface
                                                            placeholderText: agentEntry.isBlocked
                                                                ? I18n.trFor("duxHerdrFleet", "Answer blocked prompt (Enter sends)…")
                                                                : I18n.trFor("duxHerdrFleet", "Send reply or instruction…")
                                                            font.pixelSize: Theme.fontSizeSmall
                                                            onAccepted: replySendMouse.submitReply()
                                                        }

                                                        StyledRect {
                                                            id: replySendBtn
                                                            height: sendBtnLbl.implicitHeight + Theme.spacingXS * 2
                                                            width: sendBtnLbl.implicitWidth + Theme.spacingM * 2
                                                            radius: Theme.cornerRadiusSmall
                                                            color: replyInput.text.trim().length > 0 ? Theme.primary : Theme.surfaceContainer
                                                            opacity: root.triageSending ? 0.6 : 1.0

                                                            StyledText {
                                                                id: sendBtnLbl
                                                                anchors.centerIn: parent
                                                                text: root.triageSending
                                                                    ? I18n.trFor("duxHerdrFleet", "Sending…")
                                                                    : I18n.trFor("duxHerdrFleet", "Send")
                                                                font.pixelSize: Theme.fontSizeSmall
                                                                font.weight: Font.Medium
                                                                color: replyInput.text.trim().length > 0 ? Theme.onPrimary : Theme.surfaceVariantText
                                                            }

                                                            MouseArea {
                                                                id: replySendMouse
                                                                anchors.fill: parent
                                                                cursorShape: Qt.PointingHandCursor
                                                                function submitReply() {
                                                                    var payload = replyInput.text.trim();
                                                                    if (!payload)
                                                                        return;
                                                                    root.sendQuickReply(
                                                                        agentEntry.modelData.address,
                                                                        payload,
                                                                        agentEntry.isBlocked,
                                                                        (ok, err) => {
                                                                            if (ok) {
                                                                                replyInput.text = "";
                                                                                root.triageStatusMsg = I18n.trFor("duxHerdrFleet", "Sent to %1").arg(agentEntry.modelData.address);
                                                                            } else if (err) {
                                                                                root.triageStatusMsg = err;
                                                                            }
                                                                        }
                                                                    );
                                                                }
                                                                onClicked: submitReply()
                                                            }
                                                        }
                                                    }

                                                    StyledText {
                                                        visible: root.triageStatusMsg.length > 0
                                                        text: root.triageStatusMsg
                                                        font.pixelSize: Theme.fontSizeSmall
                                                        color: Theme.primary
                                                    }

                                                    Flow {
                                                        width: parent.width
                                                        spacing: Theme.spacingXS

                                                        StyledRect {
                                                            height: actOpenRow.implicitHeight + Theme.spacingXXS * 2
                                                            width: actOpenRow.implicitWidth + Theme.spacingS * 2
                                                            radius: Theme.cornerRadiusSmall
                                                            color: Theme.withAlpha(Theme.primary, 0.18)

                                                            Row {
                                                                id: actOpenRow
                                                                anchors.centerIn: parent
                                                                spacing: Theme.spacingXXS

                                                                DIcon {
                                                                    name: "open_in_new"
                                                                    size: Theme.iconSizeSmall
                                                                    color: Theme.primary
                                                                    anchors.verticalCenter: parent.verticalCenter
                                                                }
                                                                StyledText {
                                                                    text: I18n.trFor("duxHerdrFleet", "Focus")
                                                                    font.pixelSize: Theme.fontSizeSmall
                                                                    font.weight: Font.Medium
                                                                    color: Theme.primary
                                                                    anchors.verticalCenter: parent.verticalCenter
                                                                }
                                                            }

                                                            MouseArea {
                                                                anchors.fill: parent
                                                                cursorShape: Qt.PointingHandCursor
                                                                onClicked: {
                                                                    if (popout.parentPopout)
                                                                        root.fleetPopout = popout.parentPopout;
                                                                    root.focusAgent(agentEntry.modelData);
                                                                }
                                                            }
                                                        }

                                                        StyledRect {
                                                            height: actPeekRow.implicitHeight + Theme.spacingXXS * 2
                                                            width: actPeekRow.implicitWidth + Theme.spacingS * 2
                                                            radius: Theme.cornerRadiusSmall
                                                            color: Theme.surfaceContainer

                                                            Row {
                                                                id: actPeekRow
                                                                anchors.centerIn: parent
                                                                spacing: Theme.spacingXXS

                                                                DIcon {
                                                                    name: "visibility"
                                                                    size: Theme.iconSizeSmall
                                                                    color: Theme.surfaceText
                                                                    anchors.verticalCenter: parent.verticalCenter
                                                                }
                                                                StyledText {
                                                                    text: I18n.trFor("duxHerdrFleet", "Peek")
                                                                    font.pixelSize: Theme.fontSizeSmall
                                                                    color: Theme.surfaceText
                                                                    anchors.verticalCenter: parent.verticalCenter
                                                                }
                                                            }

                                                            MouseArea {
                                                                anchors.fill: parent
                                                                cursorShape: Qt.PointingHandCursor
                                                                onClicked: {
                                                                    if (popout.parentPopout)
                                                                        root.fleetPopout = popout.parentPopout;
                                                                    root.peekTerminal(agentEntry.modelData.address);
                                                                }
                                                            }
                                                        }

                                                        StyledRect {
                                                            visible: agentEntry.modelData.agent_status === "working" || agentEntry.isBlocked
                                                            height: actIntRow.implicitHeight + Theme.spacingXXS * 2
                                                            width: actIntRow.implicitWidth + Theme.spacingS * 2
                                                            radius: Theme.cornerRadiusSmall
                                                            color: Theme.surfaceContainer

                                                            Row {
                                                                id: actIntRow
                                                                anchors.centerIn: parent
                                                                spacing: Theme.spacingXXS

                                                                DIcon {
                                                                    name: "stop_circle"
                                                                    size: Theme.iconSizeSmall
                                                                    color: Theme.warning
                                                                    anchors.verticalCenter: parent.verticalCenter
                                                                }
                                                                StyledText {
                                                                    text: I18n.trFor("duxHerdrFleet", "Interrupt")
                                                                    font.pixelSize: Theme.fontSizeSmall
                                                                    color: Theme.surfaceText
                                                                    anchors.verticalCenter: parent.verticalCenter
                                                                }
                                                            }

                                                            MouseArea {
                                                                anchors.fill: parent
                                                                cursorShape: Qt.PointingHandCursor
                                                                onClicked: root.interruptAgent(agentEntry.modelData.address)
                                                            }
                                                        }

                                                        StyledRect {
                                                            readonly property bool confirming: root.confirmKillAddr === agentEntry.modelData.address
                                                            height: actKillRow.implicitHeight + Theme.spacingXXS * 2
                                                            width: actKillRow.implicitWidth + Theme.spacingS * 2
                                                            radius: Theme.cornerRadiusSmall
                                                            color: confirming ? Theme.withAlpha(Theme.error, 0.24) : Theme.surfaceContainer

                                                            Row {
                                                                id: actKillRow
                                                                anchors.centerIn: parent
                                                                spacing: Theme.spacingXXS

                                                                DIcon {
                                                                    name: "close"
                                                                    size: Theme.iconSizeSmall
                                                                    color: Theme.error
                                                                    anchors.verticalCenter: parent.verticalCenter
                                                                }
                                                                StyledText {
                                                                    text: root.confirmKillAddr === agentEntry.modelData.address
                                                                        ? I18n.trFor("duxHerdrFleet", "Confirm kill?")
                                                                        : I18n.trFor("duxHerdrFleet", "Kill")
                                                                    font.pixelSize: Theme.fontSizeSmall
                                                                    font.weight: root.confirmKillAddr === agentEntry.modelData.address ? Font.Bold : Font.Normal
                                                                    color: Theme.error
                                                                    anchors.verticalCenter: parent.verticalCenter
                                                                }
                                                            }

                                                            MouseArea {
                                                                anchors.fill: parent
                                                                cursorShape: Qt.PointingHandCursor
                                                                onClicked: root.killTerminal(agentEntry.modelData.address)
                                                            }
                                                        }
                                                    }
                                                }
                                            }
                                        }

                                        Repeater {
                                            model: agentEntry.kidsFolded ? [] : (agentEntry.modelData.sub_agents || [])

                                            delegate: StyledRect {
                                                id: subCard
                                                required property var modelData
                                                width: agentEntry.width
                                                height: subRowInner.implicitHeight + Theme.spacingXXS * 2
                                                radius: Theme.cornerRadiusSmall
                                                color: subRowMouse.containsMouse ? Theme.surfaceContainerHighest : "transparent"

                                                Row {
                                                    id: subRowInner
                                                    anchors.left: parent.left
                                                    anchors.right: parent.right
                                                    anchors.verticalCenter: parent.verticalCenter
                                                    anchors.leftMargin: Theme.spacingM
                                                    anchors.rightMargin: Theme.spacingS
                                                    spacing: Theme.spacingXS

                                                    StyledText {
                                                        text: subCard.modelData.tree_prefix || "└─ "
                                                        font.family: Theme.monoFontFamily
                                                        font.pixelSize: Theme.fontSizeSmall
                                                        color: Theme.outline
                                                        anchors.verticalCenter: parent.verticalCenter
                                                    }

                                                    StyledText {
                                                        text: subCard.modelData.agent || ""
                                                        font.pixelSize: Theme.fontSizeSmall
                                                        font.weight: Font.Medium
                                                        color: Theme.surfaceVariantText
                                                        anchors.verticalCenter: parent.verticalCenter
                                                    }

                                                    StyledText {
                                                        width: Math.max(Theme.spacingXL, subRowInner.width - Theme.spacingXL * 4)
                                                        elide: Text.ElideRight
                                                        text: subCard.modelData.title || subCard.modelData.address
                                                        font.pixelSize: Theme.fontSizeSmall
                                                        color: subCard.modelData.agent_status === "idle" ? Theme.surfaceVariantText : Theme.surfaceText
                                                        anchors.verticalCenter: parent.verticalCenter
                                                    }

                                                    StyledText {
                                                        text: subCard.modelData.duration || ""
                                                        font.pixelSize: Theme.fontSizeSmall
                                                        color: Theme.surfaceVariantText
                                                        anchors.verticalCenter: parent.verticalCenter
                                                    }

                                                    Rectangle {
                                                        width: Math.round(Theme.fontSizeSmall * 0.56)
                                                        height: width
                                                        radius: Theme.cornerRadiusFull
                                                        anchors.verticalCenter: parent.verticalCenter
                                                        color: subCard.modelData.agent_status === "idle"
                                                            ? "transparent"
                                                            : root.statusColor(subCard.modelData.agent_status)
                                                        border.width: subCard.modelData.agent_status === "idle" ? Theme.outlineWidth : 0
                                                        border.color: Theme.surfaceVariantText
                                                    }
                                                }

                                                MouseArea {
                                                    id: subRowMouse
                                                    anchors.fill: parent
                                                    hoverEnabled: true
                                                    cursorShape: Qt.PointingHandCursor
                                                    onClicked: {
                                                        searchInput.focus = false;
                                                        if (popout.parentPopout)
                                                            root.fleetPopout = popout.parentPopout;
                                                        root.focusSubAgent(subCard.modelData);
                                                    }
                                                }
                                            }
                                        }
                                    }
                                }
                            }
                        }

                        // ── 6. Headless Background Terminals ──
                        Column {
                            visible: ((root.fleet.headless || []).length > 0) && !root.hasActiveFilter
                            width: parent.width
                            spacing: Theme.spacingXXS

                            StyledRect {
                                width: parent.width
                                height: hlHdrRow.implicitHeight + Theme.spacingXS * 2
                                radius: Theme.cornerRadiusSmall
                                color: hlHdrMouse.containsMouse ? Theme.surfaceContainerHighest : "transparent"

                                Row {
                                    id: hlHdrRow
                                    anchors.left: parent.left
                                    anchors.verticalCenter: parent.verticalCenter
                                    anchors.leftMargin: Theme.spacingXS
                                    spacing: Theme.spacingXS

                                    DIcon {
                                        name: root.showHeadlessSection ? "expand_more" : "chevron_right"
                                        size: Theme.iconSizeSmall
                                        color: Theme.surfaceVariantText
                                        anchors.verticalCenter: parent.verticalCenter
                                    }

                                    StyledText {
                                        text: I18n.trFor("duxHerdrFleet", "Headless background (%1)").arg((root.fleet.headless || []).length)
                                        font.pixelSize: Theme.fontSizeSmall
                                        font.weight: Font.Medium
                                        color: Theme.surfaceVariantText
                                        anchors.verticalCenter: parent.verticalCenter
                                    }
                                }

                                MouseArea {
                                    id: hlHdrMouse
                                    anchors.fill: parent
                                    hoverEnabled: true
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: root.showHeadlessSection = !root.showHeadlessSection
                                }
                            }

                            Repeater {
                                model: root.showHeadlessSection ? (root.fleet.headless || []) : []

                                delegate: StyledRect {
                                    id: hlItem
                                    required property var modelData
                                    width: fleetListCol.width
                                    height: hlRow.implicitHeight + Theme.spacingXS * 2
                                    radius: Theme.cornerRadiusSmall
                                    color: Theme.surfaceContainer

                                    Row {
                                        id: hlRow
                                        anchors.left: parent.left
                                        anchors.right: parent.right
                                        anchors.verticalCenter: parent.verticalCenter
                                        anchors.leftMargin: Theme.spacingS
                                        anchors.rightMargin: Theme.spacingS
                                        spacing: Theme.spacingXS

                                        StyledText {
                                            width: parent.width - hlKeepBtn.width - hlKillBtn.width - Theme.spacingXS * 3
                                            elide: Text.ElideRight
                                            text: (hlItem.modelData.address || "") + " · " + (hlItem.modelData.title || "")
                                            font.pixelSize: Theme.fontSizeSmall
                                            color: Theme.surfaceText
                                            anchors.verticalCenter: parent.verticalCenter
                                        }

                                        StyledRect {
                                            id: hlKeepBtn
                                            height: hlKeepLbl.implicitHeight + Theme.spacingXXS * 2
                                            width: hlKeepLbl.implicitWidth + Theme.spacingS * 2
                                            radius: Theme.cornerRadiusXS
                                            color: Theme.withAlpha(Theme.primary, 0.18)
                                            anchors.verticalCenter: parent.verticalCenter

                                            StyledText {
                                                id: hlKeepLbl
                                                anchors.centerIn: parent
                                                text: I18n.trFor("duxHerdrFleet", "Open pane")
                                                font.pixelSize: Theme.fontSizeSmall
                                                color: Theme.primary
                                            }

                                            MouseArea {
                                                anchors.fill: parent
                                                cursorShape: Qt.PointingHandCursor
                                                onClicked: {
                                                    if (popout.parentPopout)
                                                        root.fleetPopout = popout.parentPopout;
                                                    root.keepHeadlessAsPane(hlItem.modelData.address);
                                                }
                                            }
                                        }

                                        StyledRect {
                                            id: hlKillBtn
                                            readonly property bool confirming: root.confirmKillAddr === hlItem.modelData.address
                                            height: hlKillRow.implicitHeight + Theme.spacingXXS * 2
                                            width: confirming ? (hlKillRow.implicitWidth + Theme.spacingS * 2) : (Theme.iconSizeSmall + Theme.spacingXS)
                                            radius: Theme.cornerRadiusXS
                                            color: confirming ? Theme.withAlpha(Theme.error, 0.24) : "transparent"
                                            anchors.verticalCenter: parent.verticalCenter

                                            Row {
                                                id: hlKillRow
                                                anchors.centerIn: parent
                                                spacing: Theme.spacingXXS

                                                DIcon {
                                                    name: "close"
                                                    size: Theme.iconSizeSmall
                                                    color: Theme.error
                                                    anchors.verticalCenter: parent.verticalCenter
                                                }

                                                StyledText {
                                                    visible: hlKillBtn.confirming
                                                    text: I18n.trFor("duxHerdrFleet", "Confirm kill?")
                                                    font.pixelSize: Theme.fontSizeSmall
                                                    font.weight: Font.Bold
                                                    color: Theme.error
                                                    anchors.verticalCenter: parent.verticalCenter
                                                }
                                            }

                                            MouseArea {
                                                anchors.fill: parent
                                                cursorShape: Qt.PointingHandCursor
                                                onClicked: root.killTerminal(hlItem.modelData.address)
                                            }
                                        }
                                    }
                                }
                            }
                        }

                        // ── 7. Recent Finished Terminals ──
                        Column {
                            visible: (root.totals.finished || 0) > 0 && !root.hasActiveFilter
                            width: parent.width
                            spacing: Theme.spacingXXS

                            StyledRect {
                                width: parent.width
                                height: finHdrRow.implicitHeight + Theme.spacingXS * 2
                                radius: Theme.cornerRadiusSmall
                                color: finHdrMouse.containsMouse ? Theme.surfaceContainerHighest : "transparent"

                                Row {
                                    id: finHdrRow
                                    anchors.left: parent.left
                                    anchors.right: parent.right
                                    anchors.verticalCenter: parent.verticalCenter
                                    anchors.leftMargin: Theme.spacingXS
                                    anchors.rightMargin: Theme.spacingXS
                                    spacing: Theme.spacingXS

                                    DIcon {
                                        name: root.showFinishedSection ? "expand_more" : "chevron_right"
                                        size: Theme.iconSizeSmall
                                        color: Theme.surfaceVariantText
                                        anchors.verticalCenter: parent.verticalCenter
                                    }

                                    StyledText {
                                        width: parent.width - clearFinBtn.width - Theme.iconSizeSmall - Theme.spacingM
                                        elide: Text.ElideRight
                                        text: (root.totals.finished_failed || 0) > 0
                                            ? I18n.trFor("duxHerdrFleet", "Finished (%1 · %2 failed)").arg(root.totals.finished || 0).arg(root.totals.finished_failed || 0)
                                            : I18n.trFor("duxHerdrFleet", "Finished (%1)").arg(root.totals.finished || 0)
                                        font.pixelSize: Theme.fontSizeSmall
                                        font.weight: Font.Medium
                                        color: (root.totals.finished_failed || 0) > 0 ? Theme.error : Theme.surfaceVariantText
                                        anchors.verticalCenter: parent.verticalCenter
                                    }

                                    StyledRect {
                                        id: clearFinBtn
                                        visible: root.showFinishedSection
                                        height: clearFinLbl.implicitHeight + Theme.spacingXXS * 2
                                        width: clearFinLbl.implicitWidth + Theme.spacingS * 2
                                        radius: Theme.cornerRadiusXS
                                        color: Theme.surfaceContainer
                                        anchors.verticalCenter: parent.verticalCenter

                                        StyledText {
                                            id: clearFinLbl
                                            anchors.centerIn: parent
                                            text: I18n.trFor("duxHerdrFleet", "Clear all")
                                            font.pixelSize: Theme.fontSizeSmall
                                            color: Theme.surfaceText
                                        }

                                        MouseArea {
                                            anchors.fill: parent
                                            cursorShape: Qt.PointingHandCursor
                                            onClicked: root.clearAllFinished()
                                        }
                                    }
                                }

                                MouseArea {
                                    id: finHdrMouse
                                    anchors.left: parent.left
                                    anchors.top: parent.top
                                    anchors.bottom: parent.bottom
                                    width: parent.width - (clearFinBtn.visible ? clearFinBtn.width + Theme.spacingM : 0)
                                    hoverEnabled: true
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: root.showFinishedSection = !root.showFinishedSection
                                }
                            }

                            Repeater {
                                model: root.showFinishedSection ? (root.fleet.finished || []).slice(0, 10) : []

                                delegate: StyledRect {
                                    id: finItem
                                    required property var modelData
                                    width: fleetListCol.width
                                    height: finRow.implicitHeight + Theme.spacingXXS * 2
                                    radius: Theme.cornerRadiusSmall
                                    color: Theme.surfaceContainer

                                    Row {
                                        id: finRow
                                        anchors.left: parent.left
                                        anchors.right: parent.right
                                        anchors.verticalCenter: parent.verticalCenter
                                        anchors.leftMargin: Theme.spacingS
                                        anchors.rightMargin: Theme.spacingS
                                        spacing: Theme.spacingXS

                                        Rectangle {
                                            width: Math.round(Theme.fontSizeSmall * 0.55)
                                            height: width
                                            radius: Theme.cornerRadiusFull
                                            color: finItem.modelData.failed ? Theme.error : Theme.outline
                                            anchors.verticalCenter: parent.verticalCenter
                                        }

                                        StyledText {
                                            width: parent.width - finAgoText.implicitWidth - finRmBtn.width - Theme.spacingM * 2
                                            elide: Text.ElideRight
                                            text: (finItem.modelData.title || finItem.modelData.address)
                                                + (finItem.modelData.where ? ("  ·  " + finItem.modelData.where) : "")
                                                + (finItem.modelData.failed ? ("  (" + finItem.modelData.reason + ")") : "")
                                            font.pixelSize: Theme.fontSizeSmall
                                            color: finItem.modelData.failed ? Theme.error : Theme.surfaceVariantText
                                            anchors.verticalCenter: parent.verticalCenter
                                        }

                                        StyledText {
                                            id: finAgoText
                                            text: finItem.modelData.ago || ""
                                            font.pixelSize: Theme.fontSizeSmall
                                            color: Theme.surfaceVariantText
                                            anchors.verticalCenter: parent.verticalCenter
                                        }

                                        StyledRect {
                                            id: finRmBtn
                                            width: Theme.iconSizeSmall + Theme.spacingXS
                                            height: width
                                            radius: Theme.cornerRadiusXS
                                            color: "transparent"
                                            anchors.verticalCenter: parent.verticalCenter

                                            DIcon {
                                                anchors.centerIn: parent
                                                name: "delete_outline"
                                                size: Theme.iconSizeSmall
                                                color: Theme.surfaceVariantText
                                            }

                                            MouseArea {
                                                anchors.fill: parent
                                                cursorShape: Qt.PointingHandCursor
                                                onClicked: root.removeFinished(finItem.modelData.address)
                                            }
                                        }
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }
    }
}

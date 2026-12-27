import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import Quickshell
import Quickshell.Io
import qs.Commons
import qs.Commons as Commons
import qs.Ui

// Channel Watch: a bar button with a new-video count, plus a panel listing the videos
// and the channels being watched. bin/channelwatch does all network and file work and
// prints the whole state after every command; this file only runs it and shows that.
Panel {
  id: root
  moduleName: "tech.hespe.channelwatch"
  ipcTarget: "tech.hespe.channelwatch"

  readonly property string backend: decodeURIComponent(Qt.resolvedUrl("bin/channelwatch").toString().replace(/^file:\/\//, ""))
  readonly property color foreground: bar ? bar.foreground : Commons.Color.foreground
  readonly property color urgent: bar ? bar.urgent : Commons.Color.urgent
  readonly property color dim: Qt.darker(foreground, 1.55)
  readonly property string fontFamily: bar ? bar.fontFamily : Style.font.family

  property string tab: "videos"
  property var channels: []
  property var videos: []
  property int every: 30       // minutes between automatic checks, 0 when off
  property real nextCheck: 0   // when the next one is due, 0 for never
  property real lastCheck: 0
  property int rev: -1
  property string errorCode: ""
  property real now: Date.now() / 1000
  property var actionQueue: []
  property bool forceNext: false
  property bool cursorActive: false
  property int cursorIndex: 0

  readonly property bool adding: actionProc.running && actionProc.command[1] === "add"
  readonly property var rows: tab === "videos" ? videos : channels
  // News stays until cleared by hand: seen in the morning, watched in the evening.
  readonly property var unseenIds: videos.filter(function(v) { return v.new }).map(function(v) { return v.id })
  readonly property int unseenCount: unseenIds.length

  Commons.Translations { id: strings; directory: Qt.resolvedUrl("i18n") }

  // --- backend ---------------------------------------------------------------

  function apply(line) {
    var doc
    try { doc = JSON.parse(line) } catch (e) { errorCode = "backend"; return false }
    if (doc.error) errorCode = doc.error
    // A slow check may print after a quicker edit did; never go back in time.
    if (doc.rev === undefined || doc.rev < rev) return !doc.error
    rev = doc.rev
    now = Date.now() / 1000
    channels = doc.channels
    videos = doc.videos
    every = doc.every
    nextCheck = doc.next_check
    lastCheck = doc.last_check
    cursorIndex = Math.max(0, Math.min(cursorIndex, rows.length - 1))
    return !doc.error
  }

  function enqueue(args) {
    errorCode = ""
    actionQueue = actionQueue.concat([args])
    pump()
  }

  function pump() {
    if (actionProc.running || actionQueue.length === 0) return
    actionProc.command = [backend].concat(actionQueue[0])
    actionQueue = actionQueue.slice(1)
    actionProc.running = true
  }

  function check(force) {
    if (checkProc.running) { forceNext = forceNext || force; return }
    checkProc.command = [backend, "check"].concat(force ? ["--force"] : [])
    checkProc.running = true
  }

  function clearIds(ids) { if (ids.length > 0) enqueue(["clear"].concat(ids)) }
  function addChannel() {
    var text = addField.text.trim()
    if (text !== "" && !adding) enqueue(["add", text])
  }

  function openRow(row) {
    if (!row) return
    var path = tab === "videos" ? (row.short ? "shorts/" : "watch?v=") : "channel/"
    Quickshell.execDetached(["xdg-open", "https://www.youtube.com/" + path + row.id])
  }

  function ago(when) {
    var minutes = Math.floor((now - when) / 60)
    if (minutes < 1) return strings.t("time.now")
    var unit = minutes < 60 ? "minutes" : (minutes < 1440 ? "hours" : "days")
    if (unit === "days" && minutes >= 30 * 1440)
      return new Date(when * 1000).toLocaleDateString(Qt.locale(Commons.I18n.formatLocale), Locale.ShortFormat)
    var count = Math.floor(minutes / (unit === "minutes" ? 1 : (unit === "hours" ? 60 : 1440)))
    return strings.tn("time." + unit, count).arg(Commons.I18n.formatNumber(count))
  }

  // --- navigation ------------------------------------------------------------

  function setTab(next) {
    tab = next
    errorCode = ""
    cursorIndex = 0
    cursorActive = false
    Qt.callLater(function() {
      if (root.tab === "channels" && root.channels.length === 0) addField.forceActiveFocus()
      else keyCatcher.forceActiveFocus()
    })
  }

  function moveCursor(dy) {
    pointerGate.reset()
    if (!cursorActive) cursorActive = true
    else cursorIndex = Math.max(0, Math.min(rows.length - 1, cursorIndex + dy))
    list.positionViewAtIndex(cursorIndex, ListView.Contain)
  }

  onOpenedChanged: {
    if (!opened) return
    addField.text = ""
    now = Date.now() / 1000
    setTab(channels.length === 0 ? "channels" : "videos")
    check(false)
  }

  onRowsChanged: pointerGate.reset()
  Component.onCompleted: enqueue(["state"])

  implicitWidth: button.implicitWidth
  implicitHeight: button.implicitHeight

  PointerMoveGate { id: pointerGate; referenceItem: list }

  Process {
    id: actionProc
    property bool replied: false
    onStarted: replied = false
    stdout: SplitParser {
      onRead: function(line) {
        actionProc.replied = true
        if (root.apply(line) && actionProc.command[1] === "add") addField.text = ""
      }
    }
    onExited: {
      if (!replied) root.errorCode = "backend"
      Qt.callLater(root.pump)
    }
  }

  Process {
    id: checkProc
    stdout: SplitParser { onRead: function(line) { root.apply(line) } }
    onExited: {
      if (!root.forceNext) return
      root.forceNext = false
      Qt.callLater(function() { root.check(true) })
    }
  }

  // Compares the clock each minute rather than sleeping for the whole interval, which
  // would stand still during suspend and start over whenever the shell restarts.
  Timer {
    interval: 60 * 1000
    repeat: true
    running: root.nextCheck > 0
    triggeredOnStart: true
    onTriggered: if (Date.now() / 1000 >= root.nextCheck) root.check(false)
  }

  // --- bar button ------------------------------------------------------------

  BarIconButton {
    id: button
    anchors.fill: parent
    bar: root.bar
    text: "󰗃"
    tooltipText: root.unseenCount > 0
      ? strings.tn("news", root.unseenCount).arg(Commons.I18n.formatNumber(root.unseenCount))
      : strings.t("title")
    onPressed: function(mouseButton) { root.toggle() }
  }

  Rectangle {
    visible: root.unseenCount > 0
    anchors.top: button.top
    anchors.right: button.right
    z: 10
    implicitWidth: Math.max(Style.space(14), badge.implicitWidth + Style.space(6))
    implicitHeight: Style.space(14)
    radius: height / 2
    color: Commons.Color.accent
    border.width: 1
    border.color: root.bar ? root.bar.background : "transparent"

    Label {
      id: badge
      anchors.centerIn: parent
      text: root.unseenCount > 9 ? "9+" : String(root.unseenCount)
      color: "white"
      font.pixelSize: Style.font.caption * 0.85
      font.bold: true
    }
  }

  // --- panel -----------------------------------------------------------------

  KeyboardPanel {
    id: panel
    anchorItem: button
    owner: root
    bar: root.bar
    open: root.opened
    focusTarget: root.channels.length === 0 ? addField : keyCatcher
    contentWidth: panel.fittedContentWidth(Style.space(480))
    contentHeight: panel.fittedContentHeight(Style.space(520), Style.space(520))

    PanelKeyCatcher {
      id: keyCatcher
      anchors.fill: parent
      blocked: addField.activeFocus || everyDropdown.popupOpen
      onMoveRequested: function(dx, dy) { if (dy !== 0) root.moveCursor(dy) }
      onActivateRequested: if (root.cursorActive) root.openRow(root.rows[root.cursorIndex])
      onCloseRequested: root.close()
      onTabRequested: root.setTab(root.tab === "videos" ? "channels" : "videos")
      onDeleteRequested: {
        var row = root.rows[root.cursorIndex]
        if (root.tab === "channels" && root.cursorActive && row) root.enqueue(["remove", row.id])
      }
      onTextKey: function(t) {
        var row = root.cursorActive ? root.rows[root.cursorIndex] : null
        if (t === "r") root.check(true)
        else if (t === "/") { root.setTab("channels"); Qt.callLater(function() { addField.forceActiveFocus() }) }
        else if (t === "i") { root.setTab("channels"); Qt.callLater(everyDropdown.open) }
        else if (t === "M") root.clearIds(root.unseenIds)
        else if (t === "m" && root.tab === "videos" && row && row.new) root.clearIds([row.id])
        else if (t === "s" && root.tab === "channels" && row) root.enqueue(["shorts", row.id, row.shorts ? "off" : "on"])
      }

      ColumnLayout {
        anchors.fill: parent
        spacing: Style.space(8)

        RowLayout {
          Layout.fillWidth: true
          spacing: Style.space(6)

          Label {
            text: strings.t("title")
            font.pixelSize: Style.font.title
            font.bold: true
            Layout.rightMargin: Style.space(6)
          }
          Repeater {
            model: ["videos", "channels"]
            PanelButton {
              required property string modelData
              text: strings.t("tab." + modelData)
              selected: root.tab === modelData
              onClicked: root.setTab(modelData)
            }
          }
          Item { Layout.fillWidth: true }
          PanelButton {
            iconText: "󰑐"
            iconSpinning: checkProc.running
            onClicked: root.check(true)
          }
        }

        RowLayout {
          visible: root.tab === "videos" && root.unseenCount > 0
          Layout.fillWidth: true
          spacing: Style.space(8)

          Label {
            text: strings.tn("news", root.unseenCount).arg(Commons.I18n.formatNumber(root.unseenCount))
            color: Commons.Color.accent
            font.pixelSize: Style.font.caption
            font.bold: true
          }
          Label {
            Layout.fillWidth: true
            text: strings.t("news.stays")
            color: root.dim
            font.pixelSize: Style.font.caption
          }
          SmallButton {
            text: strings.t("clear.all")
            iconText: "󰄭"
            onClicked: root.clearIds(root.unseenIds)
          }
        }

        RowLayout {
          visible: root.tab === "channels"
          Layout.fillWidth: true
          spacing: Style.space(6)

          TextField {
            id: addField
            Layout.fillWidth: true
            foreground: root.foreground
            placeholderText: strings.t("add.placeholder")
            maximumLength: 300
            Keys.onReturnPressed: root.addChannel()
            Keys.onEnterPressed: root.addChannel()
            Keys.onEscapePressed: {
              if (text !== "") text = ""
              else if (root.channels.length === 0) root.close()
              else keyCatcher.forceActiveFocus()
            }
            Keys.onDownPressed: { keyCatcher.forceActiveFocus(); root.cursorActive = true }
            Keys.onTabPressed: root.setTab("videos")
          }
          PanelButton {
            text: strings.t(root.adding ? "adding" : "add")
            bordered: true
            onClicked: root.addChannel()
          }
        }

        RowLayout {
          visible: root.tab === "channels"
          Layout.fillWidth: true
          spacing: Style.space(6)

          Label {
            Layout.fillWidth: true
            text: strings.t("every")
            color: root.dim
          }
          Dropdown {
            id: everyDropdown
            Layout.preferredWidth: Style.space(210)
            showLabel: false
            foreground: root.foreground
            fontFamily: root.fontFamily
            options: [0, 30, 60, 120, 360, 720, 1440].map(function(m) { return { value: String(m), label: strings.t("every." + m) } })
            value: String(root.every)
            onChanged: function(picked) {
              root.every = Number(picked)
              value = Qt.binding(function() { return String(root.every) })  // picking replaced it
              root.enqueue(["every", picked])
            }
            onPopupOpenChanged: if (!popupOpen) Qt.callLater(function() { keyCatcher.forceActiveFocus() })
          }
        }

        Label {
          visible: root.errorCode !== ""
          Layout.fillWidth: true
          text: root.errorCode === "" ? "" : strings.t("error." + root.errorCode)
          color: root.urgent
          font.pixelSize: Style.font.caption
          wrapMode: Text.WordWrap
        }

        Item {
          Layout.fillWidth: true
          Layout.fillHeight: true

          Label {
            anchors.centerIn: parent
            visible: root.rows.length === 0
            text: strings.t(root.channels.length === 0 ? "empty.channels" : "empty.videos")
            color: root.dim
          }
          ListView {
            id: list
            anchors.fill: parent
            clip: true
            spacing: Style.space(4)
            boundsBehavior: Flickable.StopAtBounds
            model: root.rows
            ScrollBar.vertical: ScrollBar { policy: ScrollBar.AsNeeded }
            delegate: Row {
              required property var modelData
              required property int index
              width: list.width
              EntryRow { width: parent.width; entry: parent.modelData; rowIndex: parent.index }
            }
          }
        }

        Label {
          Layout.fillWidth: true
          text: root.cursorActive ? strings.t("hint." + root.tab)
            : checkProc.running ? strings.t("checking")
            : root.lastCheck > 0 ? strings.t("checked").arg(root.ago(root.lastCheck)) : strings.t("checked.never")
          color: root.dim
          font.pixelSize: Style.font.caption
        }
      }
    }
  }

  // --- parts -----------------------------------------------------------------

  // All text goes through here: titles and names come from YouTube, so never as markup.
  component Label: Text {
    textFormat: Text.PlainText
    color: root.foreground
    font.family: root.fontFamily
    font.pixelSize: Style.font.body
    elide: Text.ElideRight
  }

  component PanelButton: Button {
    foreground: root.foreground
    fontFamily: root.fontFamily
  }

  component SmallButton: PanelButton {
    fontSize: Style.font.caption
    verticalPadding: Style.space(2)
  }

  // A video or a channel, depending on the tab.
  component EntryRow: CursorSurface {
    id: row
    property var entry: null
    property int rowIndex: 0
    readonly property bool isVideo: !!entry && entry.title !== undefined
    readonly property bool isNew: isVideo && entry.new

    hasCursor: root.cursorActive && root.cursorIndex === rowIndex
    foreground: root.foreground
    height: Style.space(isVideo ? 64 : 48)

    MouseArea {
      id: hover
      anchors.fill: parent
      hoverEnabled: true
      cursorShape: Qt.PointingHandCursor
      onPositionChanged: function(mouse) {
        if (!pointerGate.moved(hover, mouse)) return
        root.cursorActive = true
        root.cursorIndex = row.rowIndex
      }
      onClicked: root.openRow(row.entry)
    }

    RowLayout {
      anchors.fill: parent
      anchors.margins: Style.space(4)
      anchors.leftMargin: Style.space(8)
      anchors.rightMargin: Style.space(10)
      spacing: Style.space(10)

      Rectangle {
        visible: row.isVideo
        Layout.preferredWidth: Style.space(96)
        Layout.preferredHeight: Style.space(54)
        radius: Style.space(3)
        color: Style.normalFill
        clip: true

        Image {
          anchors.fill: parent
          source: row.isVideo ? "https://i.ytimg.com/vi/" + row.entry.id + "/mqdefault.jpg" : ""
          asynchronous: true
          fillMode: Image.PreserveAspectCrop
        }
      }

      ColumnLayout {
        Layout.fillWidth: true
        spacing: Style.space(1)

        Label {
          Layout.fillWidth: true
          text: !row.entry ? "" : (row.isVideo ? row.entry.title : row.entry.name)
          font.bold: true
          wrapMode: row.isVideo ? Text.Wrap : Text.NoWrap
          maximumLineCount: row.isVideo ? 2 : 1
        }
        Label {
          Layout.fillWidth: true
          text: !row.entry ? ""
            : row.isVideo ? root.ago(row.entry.published) + "  ·  " + row.entry.channel
            : row.entry.failed ? strings.t("failed")
            : row.entry.latest > 0 ? strings.t("latest").arg(root.ago(row.entry.latest)) : strings.t("latest.none")
          color: row.entry && row.entry.failed ? root.urgent : root.dim
          font.pixelSize: Style.font.caption
        }
      }

      // The highlighted row offers Clear in place of the tag.
      Label {
        visible: row.isNew && !row.hasCursor
        text: strings.t("tag.new")
        color: Commons.Color.accent
        font.pixelSize: Style.font.caption
        font.bold: true
      }
      SmallButton {
        visible: row.isNew && row.hasCursor
        text: strings.t("clear")
        iconText: "󰄬"
        onClicked: root.clearIds([row.entry.id])
      }
      SmallButton {
        visible: !row.isVideo
        text: strings.t(row.entry && row.entry.shorts ? "shorts.on" : "shorts.off")
        onClicked: root.enqueue(["shorts", row.entry.id, row.entry.shorts ? "off" : "on"])
      }
      SmallButton {
        visible: !row.isVideo && row.hasCursor
        text: strings.t("remove")
        iconText: "󰅖"
        onClicked: root.enqueue(["remove", row.entry.id])
      }
    }
  }
}

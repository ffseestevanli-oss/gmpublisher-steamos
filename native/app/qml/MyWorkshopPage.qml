import QtQuick
import QtQuick.Controls as Controls
import QtQuick.Layouts
import org.kde.kirigami as Kirigami
import io.github.gmpublisher

Kirigami.ScrollablePage {
	id: page
	title: "My Workshop"

	readonly property var backend: applicationWindow().backend
	readonly property var items: JSON.parse(backend.myItemsJson)
	readonly property var allDrafts: JSON.parse(backend.draftsJson)
	// New items that were cancelled before publishing, shown first with a Draft badge
	readonly property var drafts: allDrafts.filter(d => !d.itemId).map(d => Object.assign({}, d, { draft: true, title: d.title || "" }))
	// IDs of published items with unsaved changes, which the editor picks up again
	readonly property var editedIds: allDrafts.filter(d => d.itemId).map(d => d.itemId)
	readonly property var visibilityNames: ({ "public": "Public", "friends": "Friends only", "unlisted": "Unlisted", "private": "Private" })
	readonly property var rainbow: applicationWindow().rainbow
	property string filter: ""

	Component.onCompleted: if (backend.connected) backend.refreshMyItems()
	Connections {
		target: page.backend
		function onConnectedChanged() {
			if (page.backend.connected)
				page.backend.refreshMyItems()
		}
	}

	WorkshopTask {
		id: task
		// Show the new title, preview and so on once Steam has them
		onBusyChanged: if (!busy && publishedId !== "") page.backend.refreshMyItems()
	}
	ItemEditorDialog {
		id: editor
		task: task
	}
	DownloadDialog {
		id: downloader
		task: task
	}
	Kirigami.PromptDialog {
		id: deleteDraftPrompt
		property var draft: null
		title: "Delete this draft?"
		subtitle: "“" + (draft && draft.title !== "" ? draft.title : "Untitled draft") + "” hasn't been published, so this can't be undone. Your addon folder and files aren't touched."
		closePolicy: Controls.Popup.CloseOnEscape
		standardButtons: Kirigami.Dialog.NoButton
		customFooterActions: [
			Kirigami.Action {
				text: "Delete draft"
				icon.name: "edit-delete"
				onTriggered: {
					page.backend.deleteDraft(deleteDraftPrompt.draft.id)
					deleteDraftPrompt.close()
				}
			},
			Kirigami.Action {
				text: "Keep it"
				icon.name: "dialog-cancel"
				onTriggered: deleteDraftPrompt.close()
			}
		]
	}

	function openCard(data) {
		if (task.busy)
			return
		if (data.draft)
			editor.openDraft(data)
		else
			editor.openFor(data)
	}

	actions: [
		Kirigami.Action {
			text: "Download…"
			icon.name: "download"
			tooltip: "Download any Workshop addon by its ID or link"
			enabled: page.backend.connected && !task.busy
			onTriggered: downloader.openFor("", "")
		},
		Kirigami.Action {
			text: "Refresh"
			icon.name: "view-refresh"
			enabled: page.backend.connected && !page.backend.loadingMyItems
			onTriggered: page.backend.refreshMyItems()
		}
	]

	header: ColumnLayout {
		spacing: 0
		TaskStatus {
			Layout.fillWidth: true
			task: task
		}
		Kirigami.InlineMessage {
			Layout.fillWidth: true
			type: Kirigami.MessageType.Error
			visible: page.backend.myItemsError !== ""
			text: page.backend.myItemsError
		}
		RainbowProgressBar {
			Layout.fillWidth: true
			visible: page.backend.loadingMyItems
			indeterminate: true
		}
		RowLayout {
			Layout.fillWidth: true
			Layout.margins: Kirigami.Units.largeSpacing * 2
			Layout.bottomMargin: Kirigami.Units.largeSpacing
			spacing: Kirigami.Units.largeSpacing

			Kirigami.SearchField {
				Layout.fillWidth: true
				Layout.maximumWidth: Kirigami.Units.gridUnit * 18
				placeholderText: "Search your items…"
				onTextChanged: page.filter = text.toLowerCase()
			}
			Item {
				Layout.fillWidth: true
			}
			RainbowButton {
				text: "+ New item"
				enabled: page.backend.connected && !task.busy
				onClicked: editor.openFor(null)
			}
		}
	}

	GridView {
		id: grid
		model: page.drafts.concat(page.items).filter(item => item.title.toLowerCase().includes(page.filter) || (!item.draft && item.id.includes(page.filter)))
		leftMargin: Kirigami.Units.largeSpacing * 2
		rightMargin: Kirigami.Units.largeSpacing * 2
		bottomMargin: Kirigami.Units.largeSpacing * 2
		keyNavigationEnabled: true
		currentIndex: -1

		// As many columns of cards as fit, at least a dozen grid units wide each
		readonly property real available: width - leftMargin - rightMargin
		readonly property int columns: Math.max(1, Math.floor(available / (Kirigami.Units.gridUnit * 12)))
		cellWidth: Math.floor(available / columns)
		cellHeight: Math.round((cellWidth - Kirigami.Units.largeSpacing * 3) * 9 / 16) + Kirigami.Units.gridUnit * 7

		delegate: Controls.ItemDelegate {
			id: card
			required property var modelData
			required property int index
			readonly property bool isDraft: modelData.draft === true
			readonly property string displayTitle: modelData.title !== "" ? modelData.title : "Untitled draft"
			readonly property color accent: page.rainbow.color(index)
			width: GridView.view.cellWidth
			height: GridView.view.cellHeight
			padding: Kirigami.Units.largeSpacing
			// Each card is the whole cell minus a gap
			topInset: Kirigami.Units.smallSpacing
			bottomInset: Kirigami.Units.smallSpacing
			leftInset: Kirigami.Units.smallSpacing
			rightInset: Kirigami.Units.smallSpacing
			hoverEnabled: true

			Accessible.name: isDraft ? "Draft: " + displayTitle : displayTitle

			background: Rectangle {
				radius: Kirigami.Units.largeSpacing * 1.5
				color: card.down ? page.rainbow.selected : page.rainbow.card
				border.width: card.hovered || card.visualFocus || card.GridView.isCurrentItem ? 2 : 0
				border.color: card.accent
			}

			contentItem: ColumnLayout {
				spacing: Kirigami.Units.smallSpacing

				// The preview image, or a splash of the card's colour until Steam sends it
				Rectangle {
					Layout.fillWidth: true
					Layout.preferredHeight: Math.round(width * 9 / 16)
					radius: Kirigami.Units.smallSpacing * 2
					gradient: Gradient {
						orientation: Gradient.Vertical
						GradientStop { position: 0; color: card.accent }
						GradientStop { position: 1; color: page.rainbow.card }
					}
					clip: true

					Image {
						id: thumb
						anchors.fill: parent
						source: card.isDraft
							? (card.modelData.preview ? applicationWindow().pathToUrl(card.modelData.preview) : "")
							: card.modelData.previewUrl
						sourceSize.width: width
						fillMode: Image.PreserveAspectCrop
						asynchronous: true
					}
					Kirigami.Icon {
						anchors.centerIn: parent
						width: Kirigami.Units.iconSizes.large
						height: width
						visible: thumb.status !== Image.Ready
						source: card.isDraft ? "document-edit" : "package-x-generic"
					}
					Controls.Label {
						anchors.top: parent.top
						anchors.left: parent.left
						anchors.margins: Kirigami.Units.smallSpacing * 2
						visible: !card.isDraft && page.editedIds.includes(card.modelData.id)
						leftPadding: Kirigami.Units.smallSpacing * 2
						rightPadding: Kirigami.Units.smallSpacing * 2
						topPadding: Kirigami.Units.smallSpacing / 2
						bottomPadding: Kirigami.Units.smallSpacing / 2
						text: "Unsaved changes"
						color: "#9fd4ff"
						font.pixelSize: Kirigami.Theme.smallFont.pixelSize
						font.weight: Font.Bold
						background: Rectangle {
							radius: height / 2
							color: Qt.rgba(15 / 255, 14 / 255, 23 / 255, 0.8)
						}
					}
					Controls.Label {
						anchors.top: parent.top
						anchors.right: parent.right
						anchors.margins: Kirigami.Units.smallSpacing * 2
						leftPadding: Kirigami.Units.smallSpacing * 2
						rightPadding: Kirigami.Units.smallSpacing * 2
						topPadding: Kirigami.Units.smallSpacing / 2
						bottomPadding: Kirigami.Units.smallSpacing / 2
						text: card.isDraft ? "Draft" : page.visibilityNames[card.modelData.visibility]
						color: card.isDraft ? "#9fd4ff" : card.modelData.visibility === "public" ? "#9fe8b8" : "#ffd27a"
						font.pixelSize: Kirigami.Theme.smallFont.pixelSize
						font.weight: Font.Bold
						background: Rectangle {
							radius: height / 2
							color: Qt.rgba(15 / 255, 14 / 255, 23 / 255, 0.8)
						}
					}
				}
				Controls.Label {
					Layout.fillWidth: true
					Layout.topMargin: Kirigami.Units.smallSpacing
					text: card.displayTitle
					font.weight: Font.DemiBold
					font.italic: card.isDraft && card.modelData.title === ""
					wrapMode: Text.Wrap
					maximumLineCount: 2
					elide: Text.ElideRight
				}
				Controls.Label {
					Layout.fillWidth: true
					text: card.isDraft
						? (card.modelData.contentPath ? card.modelData.contentPath.substring(card.modelData.contentPath.lastIndexOf("/") + 1) : "No files chosen yet")
						: applicationWindow().formatSize(card.modelData.size)
							+ "  ·  ▲ " + card.modelData.upvotes + "  ▼ " + card.modelData.downvotes
					color: page.rainbow.muted
					font: Kirigami.Theme.smallFont
					elide: Text.ElideRight
				}
				Item {
					Layout.fillHeight: true
				}
				RowLayout {
					Layout.fillWidth: true
					spacing: 0

					Controls.Label {
						Layout.fillWidth: true
						text: (card.isDraft ? "Saved " : "Updated ") + new Date((card.isDraft ? card.modelData.saved : card.modelData.updated) * 1000).toLocaleDateString(Qt.locale(), Locale.ShortFormat)
						color: page.rainbow.muted
						font: Kirigami.Theme.smallFont
						elide: Text.ElideRight
					}
					Controls.ToolButton {
						icon.name: "document-edit"
						text: "Edit…"
						display: Controls.AbstractButton.IconOnly
						enabled: !task.busy
						Controls.ToolTip.text: card.isDraft ? "Continue this draft"
							: page.editedIds.includes(card.modelData.id) ? "Continue your unsaved changes" : "Edit or update"
						Controls.ToolTip.visible: hovered
						onClicked: page.openCard(card.modelData)
					}
					Controls.ToolButton {
						visible: card.isDraft
						icon.name: "edit-delete"
						text: "Delete draft"
						display: Controls.AbstractButton.IconOnly
						Controls.ToolTip.text: text
						Controls.ToolTip.visible: hovered
						onClicked: {
							deleteDraftPrompt.draft = card.modelData
							deleteDraftPrompt.open()
						}
					}
					Controls.ToolButton {
						visible: !card.isDraft
						icon.name: "download"
						text: "Download…"
						display: Controls.AbstractButton.IconOnly
						enabled: !task.busy
						Controls.ToolTip.text: "Download or extract the GMA"
						Controls.ToolTip.visible: hovered
						onClicked: downloader.openFor(card.modelData.id, card.modelData.title)
					}
					Controls.ToolButton {
						visible: !card.isDraft
						icon.name: "internet-web-browser"
						text: "Open in Steam"
						display: Controls.AbstractButton.IconOnly
						Controls.ToolTip.text: text
						Controls.ToolTip.visible: hovered
						// Opens the item's page inside the Steam client
						onClicked: Qt.openUrlExternally("steam://url/CommunityFilePage/" + card.modelData.id)
					}
				}
			}

			onClicked: page.openCard(modelData)
		}

		Kirigami.PlaceholderMessage {
			anchors.centerIn: parent
			width: parent.width - Kirigami.Units.gridUnit * 4
			visible: grid.count === 0 && !page.backend.loadingMyItems
			icon.name: "cloud-upload"
			text: !page.backend.connected ? "Waiting for Steam"
				: page.filter !== "" ? "Nothing matches your search"
				: "You haven't published any addons yet"
			explanation: !page.backend.connected
				? "Start Steam and sign in to see the addons you've published."
				: page.filter !== "" ? "" : "Choose New item to publish an addon folder or a GMA. If you cancel, it's kept here as a draft, and so are changes you don't save to an item."
		}
	}
}

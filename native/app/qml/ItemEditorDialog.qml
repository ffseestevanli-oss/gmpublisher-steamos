import QtQuick
import QtQuick.Controls as Controls
import QtQuick.Dialogs
import QtQuick.Layouts
import org.kde.kirigami as Kirigami

// Creates a Workshop item, or edits one of the user's items (see workshop_task.rs)
Kirigami.Dialog {
	id: dialog

	required property var task
	// One entry of Backend.myItemsJson, or null for a new item
	property var item: null
	readonly property bool creating: item === null
	readonly property bool steamReady: applicationWindow().backend.connected
	readonly property var types: JSON.parse(task.addonTypes())
	readonly property var allTags: JSON.parse(task.addonTags())

	// What the item has now, to send only what changed
	property string originalType: ""
	property var originalTags: []

	property string previewPath: ""
	property string addonType: ""
	property var tags: []
	property string contentPath: ""
	property string problem: ""

	// A new item that's closed without publishing is kept as a draft on My Workshop (see Backend.saveDraft)
	property string draftId: ""
	property bool submitted: false
	// The draft being published, deleted once Steam has the item
	property string publishingDraftId: ""

	title: creating ? "New Workshop item" : "Edit “" + item.title + "”"
	padding: Kirigami.Units.largeSpacing
	// Settings on the left, a tabbed editor on the right
	preferredWidth: Kirigami.Units.gridUnit * 50
	// Only Cancel, the close button and Escape close it, so a stray click outside doesn't lose the form
	closePolicy: Controls.Popup.CloseOnEscape

	onClosed: {
		if (creating && !submitted)
			saveDraft()
	}

	Connections {
		target: dialog.task
		function onBusyChanged() {
			if (dialog.task.busy || dialog.publishingDraftId === "")
				return
			if (dialog.task.created && dialog.task.publishedId !== "")
				applicationWindow().backend.deleteDraft(dialog.publishingDraftId)
			dialog.publishingDraftId = ""
		}
	}

	// True when a new item has nothing worth keeping
	function isBlank() {
		return titleField.text.trim() === "" && descriptionField.text.trim() === "" && contentPath === ""
			&& previewPath === "" && addonType === "" && tags.length === 0
	}

	function saveDraft() {
		const backend = applicationWindow().backend
		if (isBlank()) {
			// Emptying a draft and cancelling throws it away
			if (draftId !== "")
				backend.deleteDraft(draftId)
			return
		}
		if (draftId === "")
			draftId = Date.now().toString(36) + Math.floor(Math.random() * 1e6).toString(36)
		backend.saveDraft(JSON.stringify({
			id: draftId,
			saved: Math.floor(Date.now() / 1000),
			title: titleField.text,
			description: descriptionField.text,
			type: addonType,
			tags: tags,
			visibility: visibilityBox.currentIndex,
			content: contentKind,
			contentPath: contentPath,
			preview: previewPath
		}))
	}

	// Picks up a draft saved by saveDraft
	function openDraft(draft) {
		openFor(null)
		draftId = draft.id
		titleField.text = draft.title || ""
		descriptionField.text = draft.description || ""
		addonType = types.includes(draft.type) ? draft.type : ""
		tags = (draft.tags || []).filter(t => allTags.includes(t)).slice(0, 2)
		visibilityBox.currentIndex = draft.visibility || 0
		const contentIndex = contentBox.indexOfValue(draft.content || "folder")
		contentBox.currentIndex = contentIndex < 0 ? 0 : contentIndex
		contentPath = draft.contentPath || ""
		previewPath = draft.preview || ""
	}

	function openFor(workshopItem) {
		item = workshopItem
		draftId = ""
		submitted = false
		const itemTags = workshopItem ? workshopItem.tags.map(t => t.toLowerCase()) : []
		originalType = itemTags.find(t => types.includes(t)) || ""
		originalTags = itemTags.filter(t => allTags.includes(t))
		addonType = originalType
		tags = originalTags.slice()
		titleField.text = workshopItem ? workshopItem.title : ""
		descriptionField.text = workshopItem ? workshopItem.description : ""
		visibilityBox.currentIndex = 0
		contentBox.currentIndex = 0
		contentPath = ""
		previewPath = ""
		changeNote.text = ""
		descriptionTabs.currentIndex = 0
		// A new item starts with its files, since choosing a folder fills in the rest
		mainTabs.currentIndex = workshopItem ? 0 : 1
		problem = ""
		open()
	}

	readonly property string contentKind: contentBox.currentValue || "keep"

	// Fill in what an addon folder or GMA says about itself
	function useContent(path) {
		contentPath = path
		const info = task.readAddon(path)
		if (info === "")
			return
		const addon = JSON.parse(info)
		if (types.includes(addon.type))
			addonType = addon.type
		tags = (addon.tags || []).filter(t => allTags.includes(t)).slice(0, 2)
		if (creating && titleField.text.trim() === "")
			titleField.text = addon.title || ""
		if (creating && descriptionField.text.trim() === "")
			descriptionField.text = addon.description || ""
	}

	// Steam's BBCode as rich text, close enough to judge the layout before publishing
	function bbcodeToHtml(code) {
		let html = code.replace(/&/g, "&amp;").replace(/</g, "&lt;").replace(/>/g, "&gt;")
		const simple = { b: "b", i: "i", u: "u", strike: "s", h1: "h2", h2: "h3", h3: "h4", code: "pre", quote: "blockquote" }
		for (const tag in simple)
			html = html.replace(new RegExp("\\[" + tag + "\\]([\\s\\S]*?)\\[/" + tag + "\\]", "gi"), "<" + simple[tag] + ">$1</" + simple[tag] + ">")
		html = html
			.replace(/\[url=([^\]]+)\]([\s\S]*?)\[\/url\]/gi, "<a href=\"$1\">$2</a>")
			.replace(/\[url\]([\s\S]*?)\[\/url\]/gi, "<a href=\"$1\">$1</a>")
			.replace(/\[img\][\s\S]*?\[\/img\]/gi, "<i>[image]</i>")
			.replace(/\[spoiler\]([\s\S]*?)\[\/spoiler\]/gi, "<span style=\"background-color:#3a3550\">$1</span>")
			.replace(/\[hr\]\s*\[\/hr\]|\[hr\]/gi, "<hr>")
			.replace(/\[(o?)list\]([\s\S]*?)\[\/\1list\]/gi, (_, ordered, items) => {
				const tag = ordered ? "ol" : "ul"
				return "<" + tag + ">" + items.split(/\[\*\]/).slice(1).map(item => "<li>" + item.trim() + "</li>").join("") + "</" + tag + ">"
			})
		// Line breaks, except the ones right next to block elements
		return html.replace(/\n*(<\/?(?:h\d|ul|ol|li|pre|blockquote|hr)>)\n*/g, "$1").replace(/\n/g, "<br>")
	}

	// Wraps the selected description text in a BBCode tag, or inserts the tag around a placeholder
	function wrapSelection(open, close, placeholder) {
		descriptionTabs.currentIndex = 0
		const start = descriptionField.selectionStart
		const end = descriptionField.selectionEnd
		const selected = descriptionField.text.substring(start, end) || placeholder
		descriptionField.remove(start, end)
		descriptionField.insert(start, open + selected + close)
		descriptionField.select(start + open.length, start + open.length + selected.length)
		descriptionField.forceActiveFocus()
	}

	function toggleTag(tag) {
		if (tags.includes(tag))
			tags = tags.filter(t => t !== tag)
		else if (tags.length < 2)
			tags = tags.concat([tag])
	}

	function sameTags(a, b) {
		return a.length === b.length && a.every(t => b.includes(t))
	}

	function submit() {
		if (titleField.text.trim() === "")
			return problem = "Give the addon a title."
		if (addonType === "" && (creating || contentKind !== "keep"))
			return problem = "Choose the addon's type."
		if (contentKind !== "keep" && contentPath === "") {
			mainTabs.currentIndex = 1
			return problem = contentKind === "folder" ? "Choose the addon folder to upload." : "Choose the GMA to upload."
		}

		const request = {
			id: creating ? "" : item.id,
			gmaTitle: titleField.text.trim(),
			visibility: visibilityBox.currentValue,
			preview: previewPath,
			content: contentKind,
			contentPath: contentPath,
			changeNote: changeNote.text
		}
		if (creating || titleField.text.trim() !== item.title)
			request.title = titleField.text.trim()
		if (creating || descriptionField.text !== item.description)
			request.description = descriptionField.text
		// Packing a folder always writes the type and tags into the GMA, so send them along too
		if (addonType !== "" && (creating || contentKind === "folder" || addonType !== originalType || !sameTags(tags, originalTags))) {
			request.type = addonType
			request.tags = tags
		}
		// Keep the draft until Steam has the item, so a failed publish loses nothing
		if (creating) {
			saveDraft()
			publishingDraftId = draftId
		}
		submitted = true
		task.submit(JSON.stringify(request))
		close()
	}

	FileDialog {
		id: previewDialog
		title: "Choose a preview image"
		nameFilters: ["Images (*.png *.jpg *.jpeg *.gif)"]
		onAccepted: dialog.previewPath = applicationWindow().urlToPath(selectedFile)
	}
	FolderDialog {
		id: folderDialog
		title: "Choose the addon folder"
		onAccepted: dialog.useContent(applicationWindow().urlToPath(selectedFolder))
	}
	FileDialog {
		id: gmaDialog
		title: "Choose the GMA to upload"
		nameFilters: ["Garry's Mod addons (*.gma *.bin)", "All files (*)"]
		onAccepted: dialog.useContent(applicationWindow().urlToPath(selectedFile))
	}

	// A pill for the type and tag pickers. Chosen ones take a colour from the rainbow.
	// Inline components can't see the dialog's ids, so the colours are spelled out here.
	component Chip: Controls.AbstractButton {
		id: chip

		property color accent: "#20c5ff"

		leftPadding: Kirigami.Units.largeSpacing
		rightPadding: Kirigami.Units.largeSpacing
		topPadding: Kirigami.Units.smallSpacing
		bottomPadding: Kirigami.Units.smallSpacing
		opacity: enabled ? 1 : 0.4

		contentItem: Controls.Label {
			text: chip.text
			color: chip.checked ? chip.accent : Kirigami.Theme.textColor
			font.weight: chip.checked ? Font.DemiBold : Font.Normal
			horizontalAlignment: Text.AlignHCenter
			verticalAlignment: Text.AlignVCenter
		}
		background: Rectangle {
			radius: height / 2
			color: chip.checked ? "#2a2540" : chip.hovered ? "#221f30" : "transparent"
			border.width: chip.visualFocus ? 2 : 1
			border.color: chip.checked || chip.visualFocus ? chip.accent : "#3a3550"
		}
	}

	// A small uppercase label above each group in the settings rail
	component SectionLabel: Controls.Label {
		color: "#a9a4c4"
		font.pointSize: Kirigami.Theme.smallFont.pointSize
		font.weight: Font.DemiBold
		font.capitalization: Font.AllUppercase
	}

	ColumnLayout {
		spacing: Kirigami.Units.largeSpacing

		Kirigami.InlineMessage {
			Layout.fillWidth: true
			type: Kirigami.MessageType.Warning
			visible: !dialog.steamReady
			text: "Steam isn't connected. Start Steam and sign in to publish."
		}
		Kirigami.InlineMessage {
			Layout.fillWidth: true
			type: Kirigami.MessageType.Error
			visible: dialog.problem !== ""
			text: dialog.problem
		}

		RowLayout {
			Layout.fillWidth: true
			Layout.preferredHeight: Kirigami.Units.gridUnit * 26
			spacing: Kirigami.Units.largeSpacing

			// ---- Settings rail: preview, title, visibility, type and tags
			Controls.ScrollView {
				id: rail
				Layout.preferredWidth: Kirigami.Units.gridUnit * 17
				Layout.fillHeight: true
				contentWidth: availableWidth
				Controls.ScrollBar.horizontal.policy: Controls.ScrollBar.AlwaysOff

				ColumnLayout {
					width: rail.availableWidth
					spacing: Kirigami.Units.largeSpacing

					// What the Workshop shows now, next to the image that will replace it
					RowLayout {
						Layout.fillWidth: true
						spacing: Kirigami.Units.largeSpacing

						Item {
							implicitWidth: Kirigami.Units.gridUnit * 6
							implicitHeight: implicitWidth

							PreviewImage {
								anchors.fill: parent
								visible: !dialog.creating && dialog.previewPath === ""
								source: dialog.creating ? "" : dialog.item.previewUrl
							}
							PreviewImage {
								anchors.fill: parent
								visible: dialog.creating || dialog.previewPath !== ""
								source: dialog.previewPath !== "" ? applicationWindow().pathToUrl(dialog.previewPath) : ""
								highlighted: dialog.previewPath !== ""
								placeholder: "gmpublisher's icon"
							}
							MouseArea {
								anchors.fill: parent
								cursorShape: Qt.PointingHandCursor
								onClicked: previewDialog.open()
							}
						}
						ColumnLayout {
							Layout.fillWidth: true
							spacing: Kirigami.Units.smallSpacing

							SectionLabel {
								text: "Preview image"
							}
							Controls.Label {
								Layout.fillWidth: true
								text: dialog.previewPath !== ""
									? dialog.previewPath.substring(dialog.previewPath.lastIndexOf("/") + 1)
									: dialog.creating ? "None chosen" : "On the Workshop now"
								color: applicationWindow().rainbow.muted
								font: Kirigami.Theme.smallFont
								elide: Text.ElideMiddle
							}
							RowLayout {
								spacing: Kirigami.Units.smallSpacing
								Controls.Button {
									text: dialog.previewPath === "" ? "Choose…" : "Change…"
									icon.name: "insert-image"
									onClicked: previewDialog.open()
								}
								Controls.Button {
									visible: dialog.previewPath !== ""
									icon.name: "edit-undo"
									display: Controls.AbstractButton.IconOnly
									text: "Undo"
									Controls.ToolTip.text: dialog.creating ? "Remove the image" : "Keep the image on the Workshop"
									Controls.ToolTip.visible: hovered
									onClicked: dialog.previewPath = ""
								}
							}
							Controls.Label {
								Layout.fillWidth: true
								text: "PNG, JPEG or GIF, up to 1 MiB"
								color: applicationWindow().rainbow.muted
								font: Kirigami.Theme.smallFont
								wrapMode: Text.Wrap
							}
						}
					}

					ColumnLayout {
						Layout.fillWidth: true
						spacing: Kirigami.Units.smallSpacing
						SectionLabel {
							text: "Title"
						}
						Controls.TextField {
							id: titleField
							Layout.fillWidth: true
							maximumLength: 128
							placeholderText: "Your addon's name"
						}
					}

					ColumnLayout {
						Layout.fillWidth: true
						spacing: Kirigami.Units.smallSpacing
						SectionLabel {
							text: "Visibility"
						}
						Controls.ComboBox {
							id: visibilityBox
							Layout.fillWidth: true
							textRole: "text"
							valueRole: "value"
							model: [
								{ text: dialog.creating ? "Private (default)" : "Keep as it is", value: dialog.creating ? "private" : "" },
								{ text: "Private", value: "private" },
								{ text: "Friends only", value: "friends" },
								{ text: "Unlisted", value: "unlisted" },
								{ text: "Public", value: "public" }
							]
						}
					}

					ColumnLayout {
						Layout.fillWidth: true
						spacing: Kirigami.Units.smallSpacing
						SectionLabel {
							text: "Type"
						}
						Flow {
							Layout.fillWidth: true
							spacing: Kirigami.Units.smallSpacing

							Repeater {
								model: dialog.types
								delegate: Chip {
									required property string modelData
									required property int index
									text: modelData
									accent: applicationWindow().rainbow.textColors[index % applicationWindow().rainbow.textColors.length]
									checked: dialog.addonType === modelData
									onClicked: dialog.addonType = modelData
								}
							}
						}
					}

					ColumnLayout {
						Layout.fillWidth: true
						spacing: Kirigami.Units.smallSpacing
						RowLayout {
							Layout.fillWidth: true
							SectionLabel {
								Layout.fillWidth: true
								text: "Tags"
							}
							SectionLabel {
								text: dialog.tags.length + " of 2"
							}
						}
						Flow {
							Layout.fillWidth: true
							spacing: Kirigami.Units.smallSpacing

							Repeater {
								model: dialog.allTags
								delegate: Chip {
									required property string modelData
									required property int index
									text: modelData
									accent: applicationWindow().rainbow.textColors[(index + 3) % applicationWindow().rainbow.textColors.length]
									checked: dialog.tags.includes(modelData)
									enabled: checked || dialog.tags.length < 2
									onClicked: dialog.toggleTag(modelData)
								}
							}
						}
					}
				}
			}

			Kirigami.Separator {
				Layout.fillHeight: true
			}

			// ---- Tabbed editor: description and change notes, or the files to upload
			ColumnLayout {
				Layout.fillWidth: true
				Layout.fillHeight: true
				spacing: Kirigami.Units.largeSpacing

				Controls.TabBar {
					id: mainTabs
					Layout.fillWidth: true
					Controls.TabButton {
						text: "Description"
						icon.name: "story-editor"
					}
					Controls.TabButton {
						text: "Files"
						icon.name: "folder"
					}
				}

				StackLayout {
					Layout.fillWidth: true
					Layout.fillHeight: true
					currentIndex: mainTabs.currentIndex

					// Description, with a BBCode toolbar and a preview
					ColumnLayout {
						spacing: Kirigami.Units.smallSpacing

						RowLayout {
							Layout.fillWidth: true
							spacing: 0

							Repeater {
								model: [
									{ icon: "format-text-bold", tip: "Bold", open: "[b]", close: "[/b]", placeholder: "bold text" },
									{ icon: "format-text-italic", tip: "Italic", open: "[i]", close: "[/i]", placeholder: "italic text" },
									{ icon: "format-text-underline", tip: "Underline", open: "[u]", close: "[/u]", placeholder: "underlined text" },
									{ icon: "format-text-strikethrough", tip: "Strikethrough", open: "[strike]", close: "[/strike]", placeholder: "struck text" },
									{ icon: "format-font-size-more", tip: "Heading", open: "[h1]", close: "[/h1]", placeholder: "Heading" },
									{ icon: "format-list-unordered", tip: "Bulleted list", open: "[list]\n[*] ", close: "\n[/list]", placeholder: "item" },
									{ icon: "insert-link", tip: "Link", open: "[url=https://]", close: "[/url]", placeholder: "link text" },
									{ icon: "view-hidden", tip: "Spoiler", open: "[spoiler]", close: "[/spoiler]", placeholder: "hidden text" }
								]
								delegate: Controls.ToolButton {
									required property var modelData
									icon.name: modelData.icon
									text: modelData.tip
									display: Controls.AbstractButton.IconOnly
									Controls.ToolTip.text: modelData.tip
									Controls.ToolTip.visible: hovered
									Controls.ToolTip.delay: Kirigami.Units.toolTipDelay
									onClicked: dialog.wrapSelection(modelData.open, modelData.close, modelData.placeholder)
								}
							}

							Item {
								Layout.fillWidth: true
							}

							Controls.TabBar {
								id: descriptionTabs
								Controls.TabButton {
									text: "Write"
									width: implicitWidth
								}
								Controls.TabButton {
									text: "Preview"
									width: implicitWidth
								}
							}
						}

						Controls.ScrollView {
							Layout.fillWidth: true
							Layout.fillHeight: true
							Layout.minimumHeight: Kirigami.Units.gridUnit * 6
							visible: descriptionTabs.currentIndex === 0

							Controls.TextArea {
								id: descriptionField
								wrapMode: TextEdit.Wrap
								placeholderText: "Shown on the Workshop page. Steam BBCode works here."
							}
						}
						// Roughly how Steam will show the BBCode
						Controls.ScrollView {
							id: previewScroll
							Layout.fillWidth: true
							Layout.fillHeight: true
							Layout.minimumHeight: Kirigami.Units.gridUnit * 6
							visible: descriptionTabs.currentIndex === 1
							contentWidth: availableWidth
							background: Rectangle {
								color: applicationWindow().rainbow.card
								radius: Kirigami.Units.smallSpacing
								border.color: applicationWindow().rainbow.border
							}

							Controls.Label {
								width: previewScroll.availableWidth
								padding: Kirigami.Units.largeSpacing
								textFormat: Text.RichText
								wrapMode: Text.Wrap
								text: descriptionField.text.trim() === "" ? "<i>Nothing to preview yet.</i>" : dialog.bbcodeToHtml(descriptionField.text)
								onLinkActivated: link => Qt.openUrlExternally(link)
							}
						}

						ColumnLayout {
							Layout.fillWidth: true
							visible: !dialog.creating
							spacing: Kirigami.Units.smallSpacing

							SectionLabel {
								text: "Change notes"
							}
							Controls.TextArea {
								id: changeNote
								Layout.fillWidth: true
								Layout.preferredHeight: Kirigami.Units.gridUnit * 3.5
								wrapMode: TextEdit.Wrap
								placeholderText: "What changed in this update (optional)"
							}
						}
					}

					// Where the addon's files come from
					ColumnLayout {
						spacing: Kirigami.Units.largeSpacing

						ColumnLayout {
							Layout.fillWidth: true
							spacing: Kirigami.Units.smallSpacing
							SectionLabel {
								text: "Upload"
							}
							Controls.ComboBox {
								id: contentBox
								Layout.fillWidth: true
								textRole: "text"
								valueRole: "value"
								model: (dialog.creating ? [] : [{ text: "Keep the files that are on the Workshop", value: "keep" }]).concat([
									{ text: "Pack and upload an addon folder", value: "folder" },
									{ text: "Upload a GMA file", value: "gma" }
								])
								onActivated: {
									dialog.contentPath = ""
									dialog.problem = ""
								}
							}
						}

						// The chosen folder or GMA
						Rectangle {
							Layout.fillWidth: true
							visible: dialog.contentKind !== "keep"
							implicitHeight: sourceRow.implicitHeight + Kirigami.Units.largeSpacing * 2
							radius: Kirigami.Units.smallSpacing
							color: applicationWindow().rainbow.card
							border.color: applicationWindow().rainbow.border

							RowLayout {
								id: sourceRow
								anchors.fill: parent
								anchors.margins: Kirigami.Units.largeSpacing
								spacing: Kirigami.Units.largeSpacing

								Kirigami.Icon {
									source: dialog.contentKind === "folder" ? "folder" : "application-x-archive"
									implicitWidth: Kirigami.Units.iconSizes.medium
									implicitHeight: implicitWidth
								}
								ColumnLayout {
									Layout.fillWidth: true
									spacing: 0
									SectionLabel {
										text: dialog.contentKind === "folder" ? "Addon folder" : "GMA file"
									}
									Controls.Label {
										Layout.fillWidth: true
										text: dialog.contentPath || "None chosen"
										elide: Text.ElideMiddle
										opacity: dialog.contentPath === "" ? 0.7 : 1
									}
								}
								Controls.Button {
									text: "Choose…"
									icon.name: dialog.contentKind === "folder" ? "folder-open" : "document-open"
									onClicked: (dialog.contentKind === "folder" ? folderDialog : gmaDialog).open()
								}
							}
						}

						Controls.Label {
							Layout.fillWidth: true
							wrapMode: Text.Wrap
							color: applicationWindow().rainbow.muted
							text: dialog.contentKind === "keep"
								? "Only the details you change are sent to Steam. The addon's files stay as they are."
								: dialog.contentKind === "folder"
									? "The folder is packed into a GMA first. Files Garry's Mod doesn't allow, and anything matching the \"ignore\" list in its addon.json, are left out. Choosing a folder also fills in the type and tags from its addon.json."
									: "The GMA is uploaded as it is. Its type and tags are filled in from the file."
						}

						Item {
							Layout.fillHeight: true
						}
					}
				}
			}
		}

		Controls.Label {
			Layout.fillWidth: true
			wrapMode: Text.Wrap
			opacity: 0.7
			text: dialog.creating
				? "Creates a new item on the Workshop. It stays private until you choose another visibility."
				: dialog.contentKind === "keep"
					? "Saves the details you changed. The addon's files stay as they are."
					: "Replaces the addon's files on the Workshop. Players get the new version the next time Steam updates it."
		}
	}

	customFooterActions: [
		Kirigami.Action {
			text: dialog.creating ? "Publish" : "Save changes"
			icon.name: "cloud-upload"
			enabled: dialog.steamReady && !dialog.task.busy
			onTriggered: dialog.submit()
		},
		Kirigami.Action {
			text: "Cancel"
			icon.name: "dialog-cancel"
			onTriggered: dialog.close()
		}
	]
}

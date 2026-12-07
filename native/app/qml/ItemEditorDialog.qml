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

	// Closing without publishing keeps the form as a draft (see Backend.saveDraft): a new item shows up
	// on My Workshop as a draft card, and changes to an existing item come back the next time it's edited
	property string draftId: ""
	property bool submitted: false
	// The draft being published, deleted once Steam has the item
	property string publishingDraftId: ""
	// When the open draft of an existing item was saved, to say its changes were picked up. 0 for none.
	property int restoredDraftSaved: 0

	// "keep" (existing items only), "folder" or "gma"
	property string contentKind: "folder"
	// What's in garrysmod/addons, for the Files tab's picker (see Backend.addonsDirEntries)
	property var addonsEntries: []
	property string addonsFilter: ""
	// Where the Files tab's grid looks: "addons" (garrysmod/addons), "saved" (the Addon folders page) or "recent"
	property string source: "addons"

	title: creating ? "New Workshop item" : "Edit “" + item.title + "”"
	padding: Kirigami.Units.largeSpacing
	// Settings on the left, a tabbed editor on the right
	preferredWidth: Kirigami.Units.gridUnit * 56
	// Only Cancel, the close button and Escape close it, so a stray click outside doesn't lose the form
	closePolicy: Controls.Popup.CloseOnEscape

	onClosed: {
		if (!submitted)
			saveDraft()
	}

	Connections {
		target: dialog.task
		function onBusyChanged() {
			if (dialog.task.busy || dialog.publishingDraftId === "")
				return
			// publishedId is set once Steam has the new item or the edit
			if (dialog.task.publishedId !== "")
				applicationWindow().backend.deleteDraft(dialog.publishingDraftId)
			dialog.publishingDraftId = ""
		}
	}

	// True when a new item has nothing worth keeping
	function isBlank() {
		return titleField.text.trim() === "" && descriptionField.text.trim() === "" && contentPath === ""
			&& previewPath === "" && addonType === "" && tags.length === 0
	}

	// True when an existing item's form differs from what's on the Workshop
	function hasChanges() {
		return titleField.text !== item.title || descriptionField.text !== item.description
			|| addonType !== originalType || !sameTags(tags, originalTags) || visibilityBox.currentIndex !== 0
			|| contentKind !== "keep" || previewPath !== "" || changeNote.text.trim() !== ""
	}

	function saveDraft() {
		const backend = applicationWindow().backend
		if (creating ? isBlank() : !hasChanges()) {
			// Emptying a draft, or undoing every change, and cancelling throws it away
			if (draftId !== "")
				backend.deleteDraft(draftId)
			return
		}
		if (draftId === "")
			draftId = creating ? Date.now().toString(36) + Math.floor(Math.random() * 1e6).toString(36) : "item-" + item.id
		backend.saveDraft(JSON.stringify({
			id: draftId,
			// Set for changes to an existing item, which My Workshop shows on that item's card
			itemId: creating ? "" : item.id,
			saved: Math.floor(Date.now() / 1000),
			title: titleField.text,
			description: descriptionField.text,
			type: addonType,
			tags: tags,
			visibility: visibilityBox.currentIndex,
			content: contentKind,
			contentPath: contentPath,
			preview: previewPath,
			changeNote: creating ? "" : changeNote.text
		}))
	}

	// Fills the form in from a draft saved by saveDraft
	function applyDraft(draft) {
		draftId = draft.id
		titleField.text = draft.title || ""
		descriptionField.text = draft.description || ""
		addonType = types.includes(draft.type) ? draft.type : ""
		tags = (draft.tags || []).filter(t => allTags.includes(t)).slice(0, 2)
		visibilityBox.currentIndex = draft.visibility || 0
		const kinds = contentChoices.map(c => c.value)
		contentKind = kinds.includes(draft.content) ? draft.content : kinds[0]
		contentPath = draft.contentPath || ""
		previewPath = draft.preview || ""
		changeNote.text = draft.changeNote || ""
	}

	// Picks up a new item's draft from its card on My Workshop
	function openDraft(draft) {
		openFor(null)
		applyDraft(draft)
	}

	// Puts the form back to what the item has now (or empty for a new item)
	function resetForm(workshopItem) {
		item = workshopItem
		draftId = ""
		restoredDraftSaved = 0
		submitted = false
		const itemTags = workshopItem ? workshopItem.tags.map(t => t.toLowerCase()) : []
		originalType = itemTags.find(t => types.includes(t)) || ""
		originalTags = itemTags.filter(t => allTags.includes(t))
		addonType = originalType
		tags = originalTags.slice()
		titleField.text = workshopItem ? workshopItem.title : ""
		descriptionField.text = workshopItem ? workshopItem.description : ""
		visibilityBox.currentIndex = 0
		contentKind = workshopItem ? "keep" : "folder"
		contentPath = ""
		previewPath = ""
		changeNote.text = ""
		addonsFilter = ""
		source = "addons"
		problem = ""
	}

	function openFor(workshopItem) {
		resetForm(workshopItem)
		descriptionTabs.currentIndex = 0
		// A new item starts with its files, since choosing a folder fills in the rest
		mainTabs.currentIndex = workshopItem ? 0 : 1
		// Changes to this item that were closed without saving come back
		if (workshopItem) {
			const draft = JSON.parse(applicationWindow().backend.draftsJson).find(d => d.itemId === workshopItem.id)
			if (draft) {
				applyDraft(draft)
				restoredDraftSaved = draft.saved || 0
				if (contentKind !== "keep")
					mainTabs.currentIndex = 1
			}
		}
		refreshAddonsEntries()
		open()
	}

	// Throws away the picked-up changes and starts again from what's on the Workshop
	function discardDraft() {
		const id = draftId
		const workshopItem = item
		resetForm(workshopItem)
		if (id !== "")
			applicationWindow().backend.deleteDraft(id)
	}

	readonly property var contentChoices: (creating ? [] : [{ value: "keep", text: "Keep current files" }]).concat([
		{ value: "folder", text: "Addon folder" },
		{ value: "gma", text: "GMA file" }
	])

	function chooseContentKind(kind) {
		if (kind === contentKind)
			return
		contentKind = kind
		contentPath = ""
		problem = ""
		if (kind === "gma" && source === "saved")
			source = "addons"
	}

	function refreshAddonsEntries() {
		addonsEntries = JSON.parse(applicationWindow().backend.addonsDirEntries())
	}

	function baseName(path) {
		return path.substring(path.lastIndexOf("/") + 1)
	}

	function isGmaPath(path) {
		return /\.(gma|bin)$/i.test(path)
	}

	// The places the grid can show, with how many entries each has for the chosen kind
	readonly property var sources: {
		const list = [{ value: "addons", text: "garrysmod/addons", icon: "folder-games", count: sourceEntries("addons").length }]
		if (contentKind === "folder")
			list.push({ value: "saved", text: "Saved folders", icon: "bookmarks", count: sourceEntries("saved").length })
		list.push({ value: "recent", text: "Recently used", icon: "document-open-recent", count: sourceEntries("recent").length })
		return list
	}

	// Tiles for one source: {path, title, detail, warn}
	function sourceEntries(which) {
		const backend = applicationWindow().backend
		if (which === "addons")
			return addonsEntries.filter(e => e.kind === contentKind).map(e => ({
				path: e.path,
				title: e.title !== "" ? e.title : e.name,
				detail: e.title !== "" ? e.name : "",
				warn: e.kind === "folder" && !e.hasAddonJson ? "No addon.json" : "",
				modified: e.modified
			}))
		const paths = which === "saved" ? JSON.parse(backend.projectsJson) : JSON.parse(backend.recentJson)
		return paths.filter(path => isGmaPath(path) === (contentKind === "gma"))
			.map(path => ({ path: path, title: baseName(path), detail: applicationWindow().parentDir(path), warn: "", modified: 0 }))
	}

	readonly property var gridEntries: {
		if (contentKind === "keep")
			return []
		const filter = addonsFilter.trim().toLowerCase()
		return sourceEntries(source).filter(e => filter === "" || e.title.toLowerCase().includes(filter) || e.path.toLowerCase().includes(filter))
	}

	// How many files and bytes the chosen folder or GMA would upload (see WorkshopTask.contentSummary)
	readonly property var contentSummary: {
		if (contentKind === "keep" || contentPath === "")
			return null
		const summary = task.contentSummary(contentPath)
		return summary === "" ? null : JSON.parse(summary)
	}

	// Picks up a folder or GMA dropped on the Files tab, switching between folder and GMA to match
	function dropContent(url) {
		const path = applicationWindow().urlToPath(url)
		const kind = isGmaPath(path) ? "gma" : "folder"
		if (contentKind !== kind)
			chooseContentKind(kind)
		useContent(path)
	}

	// File pickers start next to the chosen file, or else in garrysmod/addons
	function pickerStart() {
		const path = contentPath !== "" ? applicationWindow().parentDir(contentPath) : applicationWindow().backend.addonsDir
		return path !== "" ? applicationWindow().pathToUrl(path) : ""
	}

	function openContentPicker() {
		const picker = contentKind === "folder" ? folderDialog : gmaDialog
		const start = pickerStart()
		if (start !== "")
			picker.currentFolder = start
		picker.open()
	}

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
		// Keep the draft until Steam has the item or the edit, so a failed upload loses nothing
		saveDraft()
		publishingDraftId = draftId
		if (contentKind !== "keep")
			applicationWindow().backend.addRecent(contentPath)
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

	// One part of the Files tab's upload switch
	component Segment: Controls.AbstractButton {
		id: segment
		leftPadding: Kirigami.Units.largeSpacing * 1.5
		rightPadding: Kirigami.Units.largeSpacing * 1.5
		topPadding: Kirigami.Units.smallSpacing * 1.5
		bottomPadding: Kirigami.Units.smallSpacing * 1.5
		hoverEnabled: true
		Accessible.role: Accessible.RadioButton
		Accessible.checked: checked
		contentItem: Controls.Label {
			text: segment.text
			color: segment.checked ? "#ffffff" : segment.hovered ? Kirigami.Theme.textColor : "#a9a4c4"
			font.weight: segment.checked ? Font.DemiBold : Font.Normal
			horizontalAlignment: Text.AlignHCenter
			verticalAlignment: Text.AlignVCenter
		}
		background: Rectangle {
			radius: height / 2
			color: segment.checked ? "#6a5cff" : segment.hovered ? "#221f30" : "transparent"
			border.width: segment.visualFocus ? 2 : 0
			border.color: "#20c5ff"
		}
	}

	ColumnLayout {
		spacing: Kirigami.Units.largeSpacing

		// Changes to this item that were closed without saving, picked up again
		Kirigami.InlineMessage {
			Layout.fillWidth: true
			type: Kirigami.MessageType.Information
			visible: !dialog.creating && dialog.restoredDraftSaved > 0
			text: "Picked up the changes you didn't save on "
				+ new Date(dialog.restoredDraftSaved * 1000).toLocaleString(Qt.locale(), Locale.ShortFormat) + "."
			actions: [
				Kirigami.Action {
					text: "Discard changes"
					icon.name: "edit-undo"
					onTriggered: dialog.discardDraft()
				}
			]
		}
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

					// Where the addon's files come from: a switch, then a grid of what's in garrysmod/addons
					// (or saved / recently used) with a drop box under it
					ColumnLayout {
						spacing: Kirigami.Units.largeSpacing

						RowLayout {
							Layout.fillWidth: true
							spacing: Kirigami.Units.largeSpacing

							Rectangle {
								implicitWidth: segments.implicitWidth + 6
								implicitHeight: segments.implicitHeight + 6
								radius: height / 2
								color: applicationWindow().rainbow.sidebar
								border.color: applicationWindow().rainbow.border
								Accessible.role: Accessible.Grouping
								Accessible.name: "Upload"

								Row {
									id: segments
									anchors.centerIn: parent
									Repeater {
										model: dialog.contentChoices
										delegate: Segment {
											required property var modelData
											text: modelData.text
											checked: dialog.contentKind === modelData.value
											onClicked: dialog.chooseContentKind(modelData.value)
										}
									}
								}
							}
							Item {
								Layout.fillWidth: true
							}
							Kirigami.SearchField {
								Layout.preferredWidth: Kirigami.Units.gridUnit * 10
								visible: dialog.contentKind !== "keep"
								text: dialog.addonsFilter
								placeholderText: "Search addons…"
								onTextChanged: dialog.addonsFilter = text
							}
						}

						RowLayout {
							Layout.fillWidth: true
							Layout.fillHeight: true
							visible: dialog.contentKind !== "keep"
							spacing: Kirigami.Units.largeSpacing

							// Where to look
							// A layout fills by default, which let this narrow column take the grid's room
							ColumnLayout {
								Layout.fillWidth: false
								Layout.preferredWidth: Kirigami.Units.gridUnit * 9
								Layout.maximumWidth: Kirigami.Units.gridUnit * 9
								Layout.fillHeight: true
								spacing: Kirigami.Units.smallSpacing

								SectionLabel {
									text: "Look in"
								}
								Repeater {
									model: dialog.sources
									delegate: Controls.ItemDelegate {
										id: sourceItem
										required property var modelData
										Layout.fillWidth: true
										highlighted: dialog.source === modelData.value
										icon.name: modelData.icon
										text: modelData.text
										onClicked: dialog.source = modelData.value
										contentItem: RowLayout {
											spacing: Kirigami.Units.smallSpacing * 2
											Kirigami.Icon {
												source: sourceItem.icon.name
												implicitWidth: Kirigami.Units.iconSizes.small
												implicitHeight: implicitWidth
											}
											Controls.Label {
												Layout.fillWidth: true
												text: sourceItem.text
												elide: Text.ElideRight
											}
											Controls.Label {
												text: sourceItem.modelData.count
												color: "#a9a4c4"
												font: Kirigami.Theme.smallFont
											}
										}
									}
								}
								Item {
									Layout.fillHeight: true
								}
								RowLayout {
									spacing: 0
									Controls.ToolButton {
										icon.name: "view-refresh"
										text: "Look again"
										display: Controls.AbstractButton.IconOnly
										Controls.ToolTip.text: "Look in garrysmod/addons again"
										Controls.ToolTip.visible: hovered
										onClicked: dialog.refreshAddonsEntries()
									}
									Controls.ToolButton {
										icon.name: "document-open-folder"
										text: "Open garrysmod/addons"
										display: Controls.AbstractButton.IconOnly
										enabled: applicationWindow().backend.addonsDir !== ""
										Controls.ToolTip.text: text
										Controls.ToolTip.visible: hovered
										onClicked: Qt.openUrlExternally(applicationWindow().pathToUrl(applicationWindow().backend.addonsDir))
									}
								}
							}

							ColumnLayout {
								Layout.fillWidth: true
								Layout.preferredWidth: Kirigami.Units.gridUnit * 30
								Layout.fillHeight: true
								spacing: Kirigami.Units.largeSpacing

								// The addons as tiles, scrolling once there are more than fit
								Controls.ScrollView {
									id: tileScroll
									Layout.fillWidth: true
									Layout.fillHeight: true
									Layout.minimumHeight: Kirigami.Units.gridUnit * 7
									Controls.ScrollBar.horizontal.policy: Controls.ScrollBar.AlwaysOff

									GridView {
										id: tiles
										clip: true
										model: dialog.gridEntries
										cellWidth: Math.floor(tileScroll.availableWidth / 3)
										cellHeight: Kirigami.Units.gridUnit * 6.5

										delegate: Controls.AbstractButton {
											id: tile
											required property var modelData
											required property int index
											readonly property bool chosen: dialog.contentPath === modelData.path
											readonly property color accent: applicationWindow().rainbow.color(index)
											width: GridView.view.cellWidth
											height: GridView.view.cellHeight
											padding: Kirigami.Units.smallSpacing
											hoverEnabled: true
											onClicked: dialog.useContent(modelData.path)
											Accessible.name: modelData.title
											Controls.ToolTip.text: modelData.path
											Controls.ToolTip.visible: hovered
											Controls.ToolTip.delay: Kirigami.Units.toolTipDelay

											contentItem: Rectangle {
												radius: Kirigami.Units.smallSpacing * 2
												color: applicationWindow().rainbow.card
												border.width: tile.chosen || tile.hovered || tile.visualFocus ? 2 : 1
												border.color: tile.chosen || tile.hovered || tile.visualFocus ? tile.accent : applicationWindow().rainbow.border
												clip: true

												Rectangle {
													id: splash
													anchors.left: parent.left
													anchors.right: parent.right
													anchors.top: parent.top
													anchors.margins: parent.border.width
													height: parent.height * 0.5
													radius: Kirigami.Units.smallSpacing * 2
													gradient: Gradient {
														orientation: Gradient.Vertical
														GradientStop { position: 0; color: tile.accent }
														GradientStop { position: 1; color: applicationWindow().rainbow.card }
													}
													Kirigami.Icon {
														anchors.centerIn: parent
														source: dialog.contentKind === "folder" ? "folder" : "application-x-archive"
														width: Kirigami.Units.iconSizes.smallMedium
														height: width
													}
												}
												Rectangle {
													anchors.top: parent.top
													anchors.right: parent.right
													anchors.margins: Kirigami.Units.smallSpacing * 2
													visible: tile.chosen
													width: Kirigami.Units.iconSizes.smallMedium
													height: width
													radius: width / 2
													color: "#2ee86b"
													Kirigami.Icon {
														anchors.centerIn: parent
														source: "checkmark"
														width: Kirigami.Units.iconSizes.small
														height: width
														color: "#0f0e17"
														isMask: true
													}
												}
												ColumnLayout {
													anchors.left: parent.left
													anchors.right: parent.right
													anchors.top: splash.bottom
													anchors.margins: Kirigami.Units.smallSpacing * 2
													spacing: 0
													Controls.Label {
														Layout.fillWidth: true
														text: tile.modelData.title
														color: applicationWindow().rainbow.text
														font.weight: Font.DemiBold
														elide: Text.ElideRight
													}
													Controls.Label {
														Layout.fillWidth: true
														text: tile.modelData.warn !== "" ? tile.modelData.warn
															: tile.modelData.modified > 0 ? new Date(tile.modelData.modified * 1000).toLocaleDateString(Qt.locale(), Locale.ShortFormat)
															: tile.modelData.detail
														color: tile.modelData.warn !== "" ? "#ffd400" : "#a9a4c4"
														font: Kirigami.Theme.smallFont
														elide: Text.ElideMiddle
													}
												}
											}
										}

										Kirigami.PlaceholderMessage {
											anchors.centerIn: parent
											width: parent.width - Kirigami.Units.gridUnit * 2
											visible: tiles.count === 0
											text: dialog.addonsFilter.trim() !== "" ? "Nothing matches"
												: dialog.source === "recent" ? "Nothing uploaded from here yet"
												: dialog.source === "saved" ? "No saved addon folders"
												: applicationWindow().backend.addonsDir === "" ? "Garry's Mod wasn't found"
												: dialog.contentKind === "folder" ? "No addon folders in garrysmod/addons" : "No GMAs in garrysmod/addons"
											explanation: dialog.source === "addons" && applicationWindow().backend.addonsDir === "" && dialog.addonsFilter.trim() === ""
												? "Start Steam so gmpublisher can find it, or drop the files below." : ""
										}
									}
								}

								// Drag an addon folder or GMA in from the file manager, or browse for one
								DropArea {
									id: dropBox
									Layout.fillWidth: true
									Layout.preferredHeight: Kirigami.Units.gridUnit * 4.5
									// Only drags carrying files, such as from Dolphin or the Steam Deck's file manager
									onEntered: drag => {
										if (!drag.hasUrls)
											drag.accepted = false
									}
									onDropped: drop => {
										if (drop.hasUrls && drop.urls.length > 0) {
											dialog.dropContent(drop.urls[0])
											drop.accept(Qt.CopyAction)
										}
									}

									Rectangle {
										anchors.fill: parent
										radius: Kirigami.Units.largeSpacing
										color: dropBox.containsDrag ? "#221f30" : "#141320"
										border.width: 2
										border.color: dropBox.containsDrag ? "#8f85ff" : applicationWindow().rainbow.border

										RowLayout {
											anchors.centerIn: parent
											spacing: Kirigami.Units.largeSpacing
											Kirigami.Icon {
												source: "document-import"
												implicitWidth: Kirigami.Units.iconSizes.medium
												implicitHeight: implicitWidth
												color: "#8f85ff"
												isMask: true
											}
											ColumnLayout {
												spacing: 0
												Controls.Label {
													text: dropBox.containsDrag ? "Let go to use it"
														: dialog.contentKind === "folder" ? "Drop an addon folder here" : "Drop a GMA here"
													color: applicationWindow().rainbow.text
													font.weight: Font.DemiBold
												}
												Controls.Label {
													text: "or browse, starting in garrysmod/addons"
													color: "#a9a4c4"
													font: Kirigami.Theme.smallFont
												}
											}
											Controls.Button {
												text: "Browse…"
												icon.name: dialog.contentKind === "folder" ? "folder-open" : "document-open"
												onClicked: dialog.openContentPicker()
											}
										}
									}
								}
							}
						}

						// What will be uploaded
						Rectangle {
							Layout.fillWidth: true
							visible: dialog.contentKind !== "keep" && dialog.contentPath !== ""
							implicitHeight: summaryRow.implicitHeight + Kirigami.Units.largeSpacing * 2
							radius: Kirigami.Units.smallSpacing
							color: applicationWindow().rainbow.card
							border.color: applicationWindow().rainbow.border

							RowLayout {
								id: summaryRow
								anchors.fill: parent
								anchors.margins: Kirigami.Units.largeSpacing
								spacing: Kirigami.Units.largeSpacing
								Kirigami.Icon {
									source: dialog.contentSummary && dialog.contentSummary.notAllowed > 0 ? "dialog-warning" : "checkmark"
									implicitWidth: Kirigami.Units.iconSizes.small
									implicitHeight: implicitWidth
									color: dialog.contentSummary && dialog.contentSummary.notAllowed > 0 ? "#ffd400" : "#2ee86b"
									isMask: true
								}
								Controls.Label {
									Layout.fillWidth: true
									textFormat: Text.StyledText
									elide: Text.ElideRight
									color: applicationWindow().rainbow.text
									text: {
										const summary = dialog.contentSummary
										let line = "Uploading <b>" + dialog.baseName(dialog.contentPath).replace(/&/g, "&amp;").replace(/</g, "&lt;") + "</b>"
										if (!summary)
											return line
										line += "<font color=\"#a9a4c4\"> · " + summary.files + (summary.files === 1 ? " file" : " files")
											+ " · " + applicationWindow().formatSize(summary.size)
										if (summary.leftOut > 0)
											line += " · " + summary.leftOut + " left out"
										line += "</font>"
										if (summary.notAllowed > 0)
											line += "<font color=\"#ffd400\"> · " + summary.notAllowed + (summary.notAllowed === 1 ? " file" : " files") + " Garry's Mod won't allow</font>"
										return line
									}
								}
								Controls.ToolButton {
									icon.name: "edit-clear"
									text: "Clear"
									display: Controls.AbstractButton.IconOnly
									Controls.ToolTip.text: "Don't use these files"
									Controls.ToolTip.visible: hovered
									onClicked: dialog.contentPath = ""
								}
							}
						}

						Controls.Label {
							Layout.fillWidth: true
							wrapMode: Text.Wrap
							color: applicationWindow().rainbow.muted
							font: dialog.contentKind === "keep" ? Kirigami.Theme.defaultFont : Kirigami.Theme.smallFont
							text: dialog.contentKind === "keep"
								? "Only the details you change are sent to Steam. The addon's files stay as they are."
								: dialog.contentKind === "folder"
									? "The folder is packed into a GMA first. Files Garry's Mod doesn't allow, and anything matching the \"ignore\" list in its addon.json, are left out. Picking a folder fills in the type and tags from its addon.json."
									: "The GMA is uploaded as it is. Its type and tags are filled in from the file."
						}

						Item {
							Layout.fillHeight: true
							visible: dialog.contentKind === "keep"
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

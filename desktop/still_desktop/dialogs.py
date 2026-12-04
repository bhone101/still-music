"""The player’s queue, metadata and library dialogs."""

from pathlib import Path
import uuid

from PySide6.QtCore import Qt
from PySide6.QtWidgets import (
    QAbstractItemView, QCheckBox, QDialog, QDialogButtonBox, QFormLayout,
    QLineEdit, QListWidget, QListWidgetItem, QMessageBox,
)

from .library import FIELDS, WRITABLE, song_count, time_label
from .services import cover_preview, cover_search
from .widgets import button, column, label, row


class Dialogs:
    def dialog(self, title, width, height):
        dialog = QDialog(self)
        dialog.setWindowTitle(title)
        dialog.resize(width, height)
        layout = column(spacing=12)
        layout.setContentsMargins(20, 16, 20, 16)
        dialog.setLayout(layout)
        return dialog, layout

    def confirm(self, title, question):
        return QMessageBox.question(
            self, title, question, QMessageBox.StandardButton.Yes | QMessageBox.StandardButton.Cancel,
            QMessageBox.StandardButton.Cancel,
        ) == QMessageBox.StandardButton.Yes

    def playlist_editor(self, playlist_id=None, smart=False, paths=()):
        existing = self.library.playlists.get(playlist_id)
        dialog, layout = self.dialog("Smart Playlist" if smart else "Playlist", 420, 280 if smart else 130)
        form = QFormLayout()
        name = QLineEdit(existing["name"] if existing else "")
        form.addRow("Name", name)
        if smart:
            rules = existing.get("rules") if existing else {}
            controls = {
                "artist": QLineEdit(rules.get("artist", "")), "genre": QLineEdit(rules.get("genre", "")),
                "favorites": QCheckBox("Favorites only"), "never": QCheckBox("No recorded listen"),
            }
            controls["favorites"].setChecked(rules.get("favorites", False))
            controls["never"].setChecked(rules.get("never", False))
            form.addRow("Artist contains", controls["artist"])
            form.addRow("Genre contains", controls["genre"])
            form.addRow(controls["favorites"])
            form.addRow(controls["never"])
            layout.addWidget(label("All enabled rules must match. Results update automatically.", "muted", True))
        layout.addLayout(form)
        buttons = QDialogButtonBox(QDialogButtonBox.StandardButton.Save | QDialogButtonBox.StandardButton.Cancel)
        layout.addWidget(buttons)
        buttons.rejected.connect(dialog.reject)

        def apply():
            title = name.text().strip()
            if not title or any(key != playlist_id and item["name"].casefold() == title.casefold()
                                for key, item in self.library.playlists.items()):
                QMessageBox.warning(dialog, "Playlist", "Enter a unique playlist name.")
                return
            key = playlist_id or uuid.uuid4().hex
            rules = None
            if smart:
                rules = {key: (item.text().strip() if isinstance(item, QLineEdit) else item.isChecked())
                         for key, item in controls.items()}
            self.library.playlists[key] = {
                "name": title, "rules": rules,
                "paths": existing["paths"] if existing else list(dict.fromkeys(paths)),
            }
            self.persist()
            self.rebuild_sidebar()
            self.navigate(key)
            dialog.accept()

        buttons.accepted.connect(apply)
        name.setFocus()
        dialog.exec()

    def playlist_picker(self, playlist_id):
        playlist = self.library.playlists[playlist_id]
        dialog, layout = self.dialog("Add songs", 475, 480)
        search = QLineEdit(placeholderText="Search your library")
        results = QListWidget()
        known = set(playlist["paths"])
        for path, track in sorted(self.library.tracks.items(), key=lambda pair: pair[1]["title"].casefold()):
            item = QListWidgetItem(f"{track['title']}  ·  {track['artist']}", results)
            item.setData(Qt.ItemDataRole.UserRole, path)
            item.setFlags(item.flags() | Qt.ItemFlag.ItemIsUserCheckable)
            item.setCheckState(Qt.CheckState.Checked if path in known else Qt.CheckState.Unchecked)
        search.textChanged.connect(lambda text: [
            results.item(i).setHidden(text.casefold() not in results.item(i).text().casefold())
            for i in range(results.count())
        ])
        layout.addWidget(search)
        layout.addWidget(results, 1)
        buttons = QDialogButtonBox(QDialogButtonBox.StandardButton.Save | QDialogButtonBox.StandardButton.Cancel)
        layout.addWidget(buttons)
        buttons.rejected.connect(dialog.reject)
        buttons.accepted.connect(dialog.accept)
        if dialog.exec():
            selected = [
                results.item(i).data(Qt.ItemDataRole.UserRole) for i in range(results.count())
                if results.item(i).checkState() == Qt.CheckState.Checked
            ]
            playlist["paths"] = [path for path in playlist["paths"] if path in selected] + [
                path for path in selected if path not in known
            ]
            self.persist()
            self.render_library()

    def playlist_menu(self, menu, playlist_id):
        playlist = self.library.playlists[playlist_id]
        smart = playlist.get("rules") is not None
        menu.addAction("Edit rules…" if smart else "Rename…", lambda: self.playlist_editor(playlist_id, smart))
        if not smart:
            menu.addAction("Add songs…", lambda: self.playlist_picker(playlist_id))
        menu.addAction("Delete Playlist…", lambda: self.delete_playlist(playlist_id))

    def delete_playlist(self, playlist_id):
        item = self.library.playlists[playlist_id]
        if self.confirm("Delete playlist?", f"Delete “{item['name']}” from your playlists?"):
            del self.library.playlists[playlist_id]
            self.persist()
            self.rebuild_sidebar()
            self.navigate("Songs")

    def show_details(self, path):
        track = self.library.tracks[path]
        dialog, layout = self.dialog("Song Details", 448, 346)
        layout.addWidget(label(track["title"], "heading", True))
        form = QFormLayout()
        values = [
            ("Artist", track["artist"]), ("Album", track["album"] or "—"), ("Codec", track["codec"]),
            ("Sample rate", f"{track['rate'] / 1000:g} kHz" if track["rate"] else "—"),
            ("Bit depth", f"{track['depth']} bit" if track["depth"] else "—"),
            ("Channels", str(track["channels"]) if track["channels"] else "—"),
            ("Bitrate", f"{round(track['bitrate'] / 1000):,} kbps" if track["bitrate"] else "—"),
            ("Duration", time_label(track["duration"])), ("Location", path),
        ]
        for key, value in values:
            text = label(value, wrap=True)
            text.setTextInteractionFlags(Qt.TextInteractionFlag.TextSelectableByMouse)
            form.addRow(key, text)
        layout.addLayout(form)
        layout.addLayout(row(None, button("Close", dialog.accept)))
        dialog.exec()

    def edit_tags(self, paths):
        editable = [path for path in paths if Path(path).suffix.lower() in WRITABLE]
        if not editable or self.mutating:
            return
        dialog, layout = self.dialog("Edit Song Info", 555, 526)
        layout.addWidget(label(f"Edit {song_count(len(editable))}", "heading"))
        if len(editable) != len(paths):
            layout.addWidget(label("Embedded editing supports FLAC, MP3 and M4A.", "muted", True))
        form = QFormLayout()
        controls = {}
        for key, title in FIELDS.items():
            candidates = {self.library.tracks[path]["tags"].get(key, "") for path in editable}
            field = QLineEdit(next(iter(candidates)) if len(candidates) == 1 else "")
            field.setPlaceholderText("Multiple values" if len(candidates) > 1 else "Empty")
            field.setAccessibleName(title)
            apply = QCheckBox(title)
            field.textEdited.connect(lambda _, check=apply: check.setChecked(True))
            form.addRow(apply, field)
            controls[key] = (apply, field)
        layout.addLayout(form)
        layout.addWidget(label("Check the fields to write. A checked empty field removes its tag.", "muted", True))
        buttons = QDialogButtonBox(QDialogButtonBox.StandardButton.Save | QDialogButtonBox.StandardButton.Cancel)
        layout.addWidget(buttons)
        buttons.rejected.connect(dialog.reject)
        buttons.accepted.connect(dialog.accept)
        if not dialog.exec():
            return
        changes = {key: field.text() for key, (apply, field) in controls.items() if apply.isChecked()}
        if not changes:
            return
        review = "\n".join(f"{FIELDS[key]}: {value or '(remove tag)'}" for key, value in changes.items())
        if self.confirm("Write Song Info?", f"Apply these changes to {song_count(len(editable))}?\n\n{review}"):
            self.file_edits(editable, lambda path: bool(self.tags.write_tags(path, changes)), "Updating song info")

    def queue_dialog(self):
        if self.queue_window and self.queue_window.isVisible():
            self.queue_window.close()
            return
        dialog, layout = self.dialog("Queue", 420, 520)
        self.queue_window = dialog
        layout.addLayout(row(label("Queue", "heading"), None, button("Close", dialog.close)))
        playing = label("", wrap=True)
        layout.addWidget(playing)
        count = label("Up next", "muted")

        class ReorderList(QListWidget):
            def dropEvent(widget, event):
                previous = widget.currentItem().data(Qt.ItemDataRole.UserRole) if widget.currentItem() else None
                super().dropEvent(event)
                if previous and event.isAccepted():
                    ordered = [widget.item(i).data(Qt.ItemDataRole.UserRole) for i in range(widget.count())]
                    self.edit_queue(lambda queue: self.queue_reorder(ordered))

        listing = ReorderList()
        listing.setDragDropMode(QAbstractItemView.DragDropMode.InternalMove)
        listing.setAccessibleName("Upcoming songs")
        listing.setDefaultDropAction(Qt.DropAction.MoveAction)
        empty = label("Your queue is clear\nUse a song’s menu to play it next or add it to the queue.", "muted", True)
        empty.setAlignment(Qt.AlignmentFlag.AlignCenter)
        undo = button("Undo", self.undo_queue)
        clear = button("Clear upcoming", lambda: self.edit_queue(lambda queue: queue.remove(
            lambda entry: entry in queue.upcoming)))
        layout.addLayout(row(count, None, undo, clear))
        layout.addWidget(listing, 1)
        layout.addWidget(empty, 1)

        def select_entry(item):
            if item:
                return next((i for i, entry in enumerate(self.library.queue.entries)
                             if entry[0] == item.data(Qt.ItemDataRole.UserRole)), None)
            return None

        def play_item(item):
            index = select_entry(item)
            if index is not None:
                self.player.start(index)

        def edit_current(operation):
            item = listing.currentItem()
            if item:
                key = item.data(Qt.ItemDataRole.UserRole)
                self.edit_queue(lambda queue: operation(queue, key))

        up = button("Move Up", lambda: edit_current(lambda queue, key: queue.move(key, -1)))
        down = button("Move Down", lambda: edit_current(lambda queue, key: queue.move(key, 1)))
        remove = button("Remove", lambda: edit_current(lambda queue, key: queue.remove(lambda entry: entry[0] == key)))
        layout.addLayout(row(up, down, None, remove))
        listing.itemActivated.connect(play_item)

        def refresh():
            track = self.player.track
            playing.setText(f"Now playing\n{track['title']}\n{track['artist']}" if track else "")
            playing.setVisible(bool(track))
            upcoming = self.library.queue.upcoming
            count.setText(f"Up next · {song_count(len(upcoming))}")
            listing.clear()
            for key, path in upcoming:
                if item := self.library.tracks.get(path):
                    new = QListWidgetItem(f"{item['title']}  ·  {item['artist']}  ·  {time_label(item['duration'])}", listing)
                    new.setData(Qt.ItemDataRole.UserRole, key)
            for widget in (listing, up, down, remove):
                widget.setVisible(bool(upcoming))
            empty.setVisible(not upcoming)
            clear.setEnabled(bool(upcoming))
            undo.setVisible(self.queue_undo is not None)

        self.queue_refresh = refresh
        dialog.finished.connect(lambda _: self.close_queue_dialog())
        refresh()
        dialog.show()

    def close_queue_dialog(self):
        if self.queue_window:
            self.queue_window.deleteLater()
        self.queue_window, self.queue_refresh = None, None

    def queue_reorder(self, keys):
        queue = self.library.queue
        entries = {entry[0]: entry for entry in queue.upcoming}
        if set(keys) == entries.keys():
            queue.entries[queue.index + 1:] = [entries[key] for key in keys]
            if not queue.shuffled:
                queue.order = [entry[0] for entry in queue.entries]

    def find_cover(self, path):
        track = self.library.tracks[path]
        dialog, layout = self.dialog("Find Album Cover", 650, 450)
        query = QLineEdit(f'{track["album"] or track["title"]} {track["albumartist"] or track["artist"]}')
        search = button("Search")
        layout.addLayout(row(query, search))
        listing = QListWidget()
        listing.setAccessibleName("Matching releases")
        preview = label("Select a release to preview its cover.", "muted", True)
        preview.setAlignment(Qt.AlignmentFlag.AlignCenter)
        preview.setFixedWidth(234)
        results = row(listing, preview)
        results.setStretch(0, 1)
        layout.addLayout(results, 1)
        use = button("Use Selected Cover", dialog.accept)
        use.setEnabled(False)
        layout.addLayout(row(None, button("Cancel", dialog.reject), use))
        selected = {"data": None, "id": None, "alive": True}

        def loaded(releases):
            if not selected["alive"]:
                return
            search.setEnabled(True)
            listing.clear()
            for release in releases:
                artists = " / ".join(item.get("name", "") for item in release.get("artist-credit", []))
                item = QListWidgetItem(f'{release["title"]}  ·  {artists}  ·  {release.get("date", "")}', listing)
                item.setData(Qt.ItemDataRole.UserRole, release["id"])
            if not releases:
                preview.setText("No matching releases.")

        def failure(error):
            if selected["alive"]:
                search.setEnabled(True)
                preview.setText(error)

        def request():
            if not query.text().strip():
                return
            search.setEnabled(False)
            use.setEnabled(False)
            selected["data"], selected["id"] = None, None
            preview.setText("Searching…")
            text = query.text().strip()
            self.run_job(lambda *_: cover_search(text), loaded, failure)

        def select(item):
            if not item:
                return
            use.setEnabled(False)
            selected["data"] = None
            release_id = item.data(Qt.ItemDataRole.UserRole)
            selected["id"] = release_id
            preview.setText("Loading cover…")

            def show(data):
                if not selected["alive"] or selected["id"] != release_id:
                    return
                image = self.cover_image(data)
                if image.isNull():
                    preview.setText("The cover image could not be read.")
                    return
                selected["data"] = data
                preview.setPixmap(image.scaled(225, 225, Qt.AspectRatioMode.KeepAspectRatio,
                                               Qt.TransformationMode.SmoothTransformation))
                use.setEnabled(True)

            self.run_job(lambda *_: cover_preview(release_id), show,
                         lambda _: failure("This release has no available cover.")
                         if selected["id"] == release_id else None)

        search.clicked.connect(request)
        query.returnPressed.connect(request)
        listing.currentItemChanged.connect(lambda item, _: select(item))
        accepted = dialog.exec()
        selected["alive"] = False
        if accepted and selected["data"]:
            self.apply_cover(path, selected["data"])

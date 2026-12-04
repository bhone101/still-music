"""Still's Windows and Linux main window."""

import collections
from contextlib import suppress
from pathlib import Path
import time

from PySide6.QtCore import QBuffer, QCollator, QEvent, QIODevice, QSize, Qt, QTimer, QUrl
from PySide6.QtGui import QColor, QDesktopServices, QGuiApplication, QImageReader, QKeySequence, QPixmap, QShortcut
from PySide6.QtWidgets import (
    QAbstractItemView, QApplication, QFileDialog, QFrame, QLineEdit, QListWidget, QListWidgetItem,
    QMainWindow, QMenu, QMessageBox, QProgressDialog, QSizePolicy, QStackedWidget,
)

from .dialogs import Dialogs
from .library import (
    CODECS, DISCOVERY, GROUP_SECTIONS, WRITABLE, Queue, album_key, artists, atomic_edit,
    groups, local_lyrics, parse_lyrics, read_lyrics_file, read_track, song_count, time_label,
)
from .media import media_controls
from .native import Tags
from .player import Player
from .services import Job, MAX_IMAGE, online_lyrics, scan
from .settings import Settings
from .widgets import (
    DARK, GLYPHS, LIGHT, CoverButton, LibraryDelegate, LyricsPanel, Record, SeekSlider,
    button, column, frame, icon, label, row, stylesheet,
)


class PlaybackBar(QFrame):
    def mouseReleaseEvent(self, event):
        if event.button() == Qt.MouseButton.LeftButton:
            self.window().open_player()
        super().mouseReleaseEvent(event)


class Window(QMainWindow, Dialogs, Settings):
    def __init__(self, library, audio=None):
        super().__init__()
        self.library = library
        self.tags = Tags()
        self.player = Player(library, audio, self)
        self.section = "Songs"
        self.group_key = None
        self.group_scroll = 0
        self.compact = False
        self.visible_paths = []
        self.jobs = {}
        self.import_job = self.health_job = None
        self.mutating = False
        self.queue_window = self.queue_refresh = self.queue_undo = None
        self.colors = LIGHT
        self.icons = []
        self.art_cache = collections.OrderedDict()
        self.pending_art = set()
        self.art_revision = 0
        self.lyric_target = None
        self.displayed_lyrics = ""
        self.lyric_cache = collections.OrderedDict()
        self.lyric_requests = set()
        self.lyric_revisions = {}
        self.collator = QCollator()
        self.collator.setNumericMode(True)
        self.collator.setCaseSensitivity(Qt.CaseSensitivity.CaseInsensitive)
        self.setWindowTitle("Still Music")
        self.setMinimumSize(640, 480)
        self.resize(1100, 740)
        self.setAcceptDrops(True)
        self.statusBar().setSizeGripEnabled(False)
        self.statusBar().messageChanged.connect(lambda text: self.statusBar().setVisible(bool(text)))
        self.statusBar().hide()
        self.save_timer = QTimer(self, interval=260, singleShot=True)
        self.save_timer.timeout.connect(self.persist)
        self.search_timer = QTimer(self, interval=65, singleShot=True)
        self.search_timer.timeout.connect(self.render_library)
        self.feedback_timer = QTimer(self, interval=8000, singleShot=True)
        self.feedback_timer.timeout.connect(self.clear_feedback)
        self.root = frame("paper")
        self.setCentralWidget(self.root)
        main = row(spacing=0)
        self.root.setLayout(main)
        self.sidebar = self.make_sidebar()
        main.addWidget(self.sidebar)
        self.pages = QStackedWidget()
        main.addWidget(self.pages, 1)
        self.library_page = frame("paper")
        self.pages.addWidget(self.library_page)
        content = column(spacing=0)
        self.library_page.setLayout(content)
        content.addWidget(self.make_toolbar())
        self.body = QStackedWidget()
        content.addWidget(self.body, 1)
        self.empty = self.make_empty()
        self.results = self.make_results()
        self.settings = self.settings_page()
        self.health = self.health_page()
        for widget in (self.empty, self.results, self.settings, self.health):
            self.body.addWidget(widget)
        self.bottom = self.make_player_bar(False)
        bottom_row = column()
        bottom_row.setContentsMargins(16, 0, 16, 12)
        bottom_row.addWidget(self.bottom["frame"])
        content.addLayout(bottom_row)
        self.now = self.make_now_playing()
        self.pages.addWidget(self.now)
        self.make_menu()
        self.player.changed.connect(self.update_player)
        self.player.queue_changed.connect(self.update_queue)
        self.player.clock.connect(self.update_clock)
        self.player.problem.connect(self.show_message)
        self.player.listened.connect(self.history_changed)
        self.player.checkpoint.connect(self.save_timer.start)
        QGuiApplication.styleHints().colorSchemeChanged.connect(lambda _: self.update_theme())
        self.update_theme()
        self.rebuild_sidebar()
        self.render_library()
        self.update_player()
        self.media = media_controls(self)
        QTimer.singleShot(0, self.resize_content)
        self.folder_timer = QTimer(self, interval=60_000)
        self.folder_timer.timeout.connect(lambda: self.scan_folders(automatic=True))
        self.folder_timer.start()
        if self.library.roots:
            QTimer.singleShot(400, lambda: self.scan_folders(automatic=True))

    @property
    def scale(self):
        return self.library.settings["size"] / 100

    @property
    def current_playlist(self):
        return self.library.playlists.get(self.section)

    def make_sidebar(self):
        self.nav = QListWidget()
        self.nav.setObjectName("nav")
        self.nav.setAccessibleName("Library navigation")
        self.nav.setContextMenuPolicy(Qt.ContextMenuPolicy.CustomContextMenu)
        self.nav.customContextMenuRequested.connect(self.sidebar_context)
        self.nav.itemClicked.connect(lambda item: self.navigate(item.data(Qt.ItemDataRole.UserRole)))
        self.nav.itemActivated.connect(lambda item: self.navigate(item.data(Qt.ItemDataRole.UserRole)))
        self.nav.setHorizontalScrollBarPolicy(Qt.ScrollBarPolicy.ScrollBarAlwaysOff)
        self.create_playlist = self.icon_button("plus", "Create playlist", track_theme=False)
        self.health_button = button("✓   Library Health", lambda: self.navigate("Library Health"), "Library Health", "trackLink")
        self.settings_button = button("⚙   Settings", lambda: self.navigate("Settings"), "Settings", "trackLink")
        layout = column(self.nav, spacing=6)
        layout.setStretch(0, 1)
        divider = frame("sidebarDivider")
        divider.setFixedHeight(1)
        layout.addWidget(divider)
        layout.addWidget(self.health_button)
        layout.addWidget(self.settings_button)
        layout.setContentsMargins(10, 8, 10, 12)
        sidebar = frame("sidebar", layout)
        sidebar.setFixedWidth(230)
        return sidebar

    def rebuild_sidebar(self):
        self.nav.clear()

        def head(title, control=None):
            item = QListWidgetItem(self.nav)
            item.setFlags(Qt.ItemFlag.NoItemFlags)
            title_label = label(title, "navHeading")
            widget = frame("", row(title_label, None, *([control] if control else [])))
            item.setSizeHint(QSize(100, 38 if control else 28))
            self.nav.setItemWidget(item, widget)

        def entry(title, key=None, glyph=None):
            item = QListWidgetItem(f"{glyph or GLYPHS.get(title, '≡')}   {title}", self.nav)
            item.setData(Qt.ItemDataRole.UserRole, key or title)
            item.setData(Qt.ItemDataRole.AccessibleTextRole, title)
            if (key or title) == self.section:
                self.nav.setCurrentItem(item)

        head("Library")
        for title in ("Songs", *GROUP_SECTIONS):
            entry(title)
        head("For You")
        for title in ("Favorites", *DISCOVERY):
            entry(title)
        self.create_playlist = self.icon_button("plus", "Create playlist", track_theme=False)
        self.create_playlist.setIcon(icon("plus", self.colors["ink"]))
        menu = QMenu(self.create_playlist)
        menu.addAction("New playlist…", lambda: self.playlist_editor())
        menu.addAction("New smart playlist…", lambda: self.playlist_editor(smart=True))
        self.create_playlist.setMenu(menu)
        head("Playlists", self.create_playlist)
        if not self.library.playlists:
            head("Your playlists appear here.")
        for key, playlist in self.library.playlists.items():
            entry(playlist["name"], key, "◉" if playlist.get("rules") is not None else "≡")

    def make_toolbar(self):
        self.sidebar_toggle = self.icon_button("sidebar", "Show or hide sidebar", self.toggle_sidebar)
        self.import_button = button("＋  Add music", self.add_music, "Add music")
        self.scan_button = button("↻  Scan", self.scan_folders, "Scan music folders")
        self.message_button = button("ⓘ", self.read_message, "Read the latest player message", "flat")
        self.message_button.hide()
        self.message = ""
        layout = row(self.sidebar_toggle, self.import_button, self.scan_button, None, self.message_button, spacing=12)
        layout.setContentsMargins(16, 9, 16, 9)
        return frame("toolbar", layout)

    def make_empty(self):
        layout = column(spacing=0)
        layout.addStretch(1)
        layout.addWidget(Record(), 0, Qt.AlignmentFlag.AlignHCenter)
        layout.addSpacing(28)
        layout.addWidget(label("Just you and the music.", "hero"), 0, Qt.AlignmentFlag.AlignHCenter)
        layout.addSpacing(9)
        layout.addWidget(label("Drop your files or a folder here to get started.", "muted"), 0, Qt.AlignmentFlag.AlignHCenter)
        layout.addSpacing(21)
        layout.addWidget(button("Choose music", self.add_music, name="primary"), 0, Qt.AlignmentFlag.AlignHCenter)
        layout.addSpacing(18)
        formats = label("FLAC / ALAC / WAV / AIFF / MP3 / AAC / Opus / Ogg / APE / WavPack", "mono", True)
        formats.setAlignment(Qt.AlignmentFlag.AlignCenter)
        layout.addWidget(formats)
        layout.addStretch(1)
        layout.addWidget(label("Your files. Their original quality.", "small"), 0, Qt.AlignmentFlag.AlignHCenter)
        layout.setContentsMargins(12, 12, 12, 23)
        return frame("paper", layout)

    def make_results(self):
        self.group_back = self.icon_button("back", "Back to groups", self.back_group)
        self.heading = label("Songs", "heading")
        self.heading.setSizePolicy(QSizePolicy.Policy.Ignored, QSizePolicy.Policy.Preferred)
        self.count = label("", "small")
        self.library_play = button("Play", self.play_visible)
        self.playlist_add = button("Add songs", self.playlist_action)
        self.playlist_more = self.icon_button("more", "Playlist actions", self.show_playlist_menu)
        self.sort_button = button("⇅", self.show_sort, "Sort library", "flat")
        self.rules_label = label("", "muted", True)

        self.search = QLineEdit()
        self.search_icon = self.search.addAction(icon("search", self.colors["muted"], 16), QLineEdit.ActionPosition.LeadingPosition)
        self.search.setClearButtonEnabled(True)
        self.search.textChanged.connect(lambda _: self.search_timer.start())
        self.search.returnPressed.connect(self.focus_result)
        self.search.installEventFilter(self)
        self.results_list = QListWidget()
        self.results_list.setAccessibleName("Library results")
        self.results_list.setMouseTracking(True)
        self.results_list.setVerticalScrollMode(QAbstractItemView.ScrollMode.ScrollPerPixel)
        self.results_list.setHorizontalScrollBarPolicy(Qt.ScrollBarPolicy.ScrollBarAlwaysOff)
        self.results_list.setItemDelegate(LibraryDelegate(self, self.results_list))
        self.results_list.setSelectionMode(QAbstractItemView.SelectionMode.ExtendedSelection)
        self.results_list.setContextMenuPolicy(Qt.ContextMenuPolicy.CustomContextMenu)
        self.results_list.customContextMenuRequested.connect(self.song_context)
        self.results_list.itemActivated.connect(self.activate_item)
        self.results_list.viewport().installEventFilter(self)
        self.results_list.installEventFilter(self)
        self.no_results = frame("", column(spacing=8))
        self.no_results_title = label("", "muted", True)
        self.no_results_title.setAlignment(Qt.AlignmentFlag.AlignCenter)
        self.no_results_hint = label("", "small", True)
        self.no_results_hint.setAlignment(Qt.AlignmentFlag.AlignCenter)
        self.no_results_clear = button("Clear search", self.clear_search)
        self.no_results.layout().addSpacing(36)
        self.no_results.layout().addWidget(self.no_results_title)
        self.no_results.layout().addWidget(self.no_results_hint)
        self.no_results.layout().addWidget(self.no_results_clear, 0, Qt.AlignmentFlag.AlignHCenter)
        self.no_results.layout().addStretch()
        layout = column(spacing=9)
        layout.setContentsMargins(22, 12, 22, 10)
        layout.addLayout(row(self.group_back, self.heading, self.count, self.playlist_add,
                             self.library_play, self.playlist_more, self.sort_button))
        layout.itemAt(0).layout().setStretch(1, 1)
        layout.addWidget(self.rules_label)
        layout.addWidget(self.search)
        layout.addWidget(self.results_list, 1)
        layout.addWidget(self.no_results, 1)
        return frame("paper", layout)

    def icon_button(self, name, accessible, action=None, track_theme=True):
        widget = button("", action, accessible, "flat")
        widget.setFixedSize(34, 34)
        if track_theme:
            self.icons.append((widget, name))
        return widget

    def make_player_bar(self, expanded):
        cover = CoverButton(self, 56 if expanded else 48, self.open_player)
        title = button("", self.browse_album, name="trackLink")
        title.setSizePolicy(QSizePolicy.Policy.Ignored, QSizePolicy.Policy.Fixed)
        title.setMaximumHeight(25)
        artist = button("", self.browse_artist, name="artistLink")
        artist.setSizePolicy(QSizePolicy.Policy.Ignored, QSizePolicy.Policy.Fixed)
        artist.setMaximumHeight(23)
        info = row(cover, spacing=9)
        info.addLayout(column(title, artist, spacing=0), 1)
        favorite = button("♡", self.favorite_current, "Toggle favorite", "flat")
        favorite.setFixedWidth(29)
        info.addWidget(favorite)

        shuffle = self.icon_button("shuffle", "Shuffle", self.shuffle)
        shuffle.setCheckable(True)
        previous = self.icon_button("previous", "Previous track", self.player.previous)
        play = self.icon_button("play", "Play", self.toggle_play)
        pause = self.icon_button("pause", "Pause", self.toggle_play)
        next_button = self.icon_button("next", "Next track", self.player.next)
        repeat = self.icon_button("repeat", "Repeat song", self.repeat)
        repeat.setCheckable(True)
        for transport_button in (play, pause):
            transport_button.setObjectName("playButton")
            side = 48 if expanded else 38
            transport_button.setFixedSize(side, side)
        buttons = row(None, shuffle, previous, play, pause, next_button, repeat, None, spacing=3)
        slider = SeekSlider("Playback position", 10000)
        slider.sliderReleased.connect(lambda: self.seek_from(slider))
        slider.actionTriggered.connect(lambda _: self.key_seek(slider))
        elapsed = label("0:00", "mono")
        duration = label("0:00", "mono")
        progress = row(elapsed, slider, duration)
        progress.setStretch(1, 1)
        transport = column(spacing=0)

        queue = self.icon_button("queue", "Queue", self.queue_dialog)
        queue_count = label("", "small")
        queue_count.hide()
        sleep = self.icon_button("sleep", "Sleep Timer", self.sleep_menu)
        speaker = self.icon_button("volume", "Mute or restore volume", self.mute)
        speaker.setFixedSize(28, 28)
        vol = SeekSlider("Volume", 100)
        vol.setValue(self.library.settings["volume"])
        vol.valueChanged.connect(lambda value: self.set_setting("volume", value))
        vol.setFixedWidth(69)
        extras = row(None, queue, queue_count, sleep, speaker, vol, spacing=3)
        if expanded:
            layout = column(spacing=8)
            layout.addLayout(info)
            layout.addLayout(progress)
            layout.addLayout(buttons)
            layout.addLayout(extras)
        else:
            layout = row(spacing=14)
            layout.addLayout(info, 2)
            layout.addLayout(transport, 3)
            layout.addLayout(extras, 2)
        layout.setContentsMargins(14, 10, 14, 10)
        widget = PlaybackBar()
        widget.setObjectName("playerBar")
        if not expanded:
            transport.addLayout(buttons)
            transport.addLayout(progress)
        widget.setLayout(layout)
        return dict(frame=widget, cover=cover, title=title, artist=artist, favorite=favorite,
                    slider=slider, elapsed=elapsed, duration=duration, shuffle=shuffle,
                    previous=previous, play=play, pause=pause, next=next_button, repeat=repeat,
                    queue=queue, queue_count=queue_count, sleep=sleep, volume=vol, speaker=speaker)

    def make_now_playing(self):
        self.back_to_library = button("⌄  Back to library", self.close_player, name="flat")
        self.back_to_library.setStyleSheet("font-size: 16px; font-weight: 600;")
        self.lyrics_action = button("⋯  Lyrics actions", self.lyrics_menu, name="flat")
        self.lyrics_panel = LyricsPanel(self)
        self.expanded_art = CoverButton(self, 300, self.now_art_menu)
        self.expanded_art.setAccessibleName("Now playing artwork actions")
        self.expanded = self.make_player_bar(True)
        self.expanded_details = label("", "mono")
        self.expanded["frame"].layout().insertWidget(1, self.expanded_details)
        self.cover_column = column(self.expanded_art, self.expanded["frame"], None, spacing=10)
        self.cover_side = frame("paper", self.cover_column)
        self.now_content = row(self.cover_side, self.lyrics_panel, spacing=25)
        self.now_content.setStretch(0, 1)
        self.now_content.setStretch(1, 1)
        root = column(spacing=13)
        root.setContentsMargins(23, 10, 23, 20)
        root.addLayout(row(self.back_to_library, None, self.lyrics_action))
        root.addLayout(self.now_content, 1)
        self.now_layout = root
        return frame("paper", root)

    def make_menu(self):
        menus = self.menuBar()
        files = menus.addMenu("&File")
        files.addAction("Add Music…", QKeySequence.StandardKey.Open, self.add_music)
        files.addAction("Scan Music Folders", self.scan_folders)
        files.addAction("Edit Song Info…", QKeySequence("Ctrl+I"), lambda: self.edit_tags(self.selected_paths()))
        files.addSeparator()
        files.addAction("Quit Still Music", QKeySequence.StandardKey.Quit, self.close)
        view = menus.addMenu("&View")
        view.addAction("Find Music", QKeySequence.StandardKey.Find, self.find_music)
        view.addAction("Show or Hide Sidebar", QKeySequence("Ctrl+Shift+S"), self.toggle_sidebar)
        view.addAction("Now Playing", QKeySequence("Ctrl+Return"), self.open_player)
        view.addAction("Full Screen", QKeySequence("F11"), self.toggle_fullscreen)
        view.addAction("Settings", self.settings_button.click)
        controls = menus.addMenu("&Playback")
        controls.addAction("Play/Pause", self.toggle_play)
        controls.addAction("Previous Track", QKeySequence("Ctrl+Left"), self.player.previous)
        controls.addAction("Next Track", QKeySequence("Ctrl+Right"), self.player.next)
        controls.addAction("Shuffle", self.shuffle)
        controls.addAction("Repeat Song", self.repeat)
        controls.addAction("Queue", self.queue_dialog)
        for key, action in (
            ("Space", self.keyboard_play), ("Escape", self.escape),
            (Qt.Key.Key_MediaTogglePlayPause, self.toggle_play), (Qt.Key.Key_MediaNext, self.player.next),
            (Qt.Key.Key_MediaPrevious, self.player.previous), (Qt.Key.Key_MediaPlay, self.toggle_play),
            (Qt.Key.Key_MediaPause, self.player.pause),
        ):
            QShortcut(QKeySequence(key), self, activated=action)

    def eventFilter(self, watched, event):
        if event.type() == QEvent.Type.KeyPress:
            key = event.key()
            if watched is self.search and key == Qt.Key.Key_Down:
                self.focus_result()
                return True
            if watched is self.results_list and key in (Qt.Key.Key_Return, Qt.Key.Key_Enter):
                self.activate_item(self.results_list.currentItem())
                return True
        if watched is self.results_list.viewport() and event.type() == QEvent.Type.MouseButtonRelease:
            if event.button() == Qt.MouseButton.LeftButton:
                point = event.position().toPoint()
                item = self.results_list.itemAt(point)
                if item:
                    is_group, path, *_ = item.data(Qt.ItemDataRole.UserRole)
                    if is_group:
                        self.activate_item(item)
                        return True
                    distance = self.results_list.viewport().width() - point.x()
                    if distance <= 31:
                        self.song_context(point)
                        return True
                    if distance <= 62:
                        self.toggle_favorite(path)
                        return True
        return super().eventFilter(watched, event)

    def resizeEvent(self, event):
        super().resizeEvent(event)
        if hasattr(self, "now"):
            self.resize_content()

    def resize_content(self):
        compact = self.width() < 850 + 1000 * max(0, self.scale - 1)
        if compact != self.compact:
            self.compact = compact
            self.sidebar.setVisible(not compact)
            self.import_button.setText("＋" if compact else "＋  Add music")
            self.scan_button.setText("↻" if compact else "↻  Scan")
            self.results_list.doItemsLayout()
        detail = self.width() - (self.sidebar.width() if self.sidebar.isVisible() else 0)
        self.expanded_art.setFixedSize(*([max(145, min(520, int(detail * 0.42), self.height() - 320))] * 2))
        if compact:
            self.now_content.removeWidget(self.cover_side)
            if self.now_layout.indexOf(self.cover_side) < 0:
                self.now_layout.addWidget(self.cover_side)
        elif self.now_content.indexOf(self.cover_side) < 0:
            self.now_layout.removeWidget(self.cover_side)
            self.now_content.insertWidget(0, self.cover_side, 1)
        self.expanded_art.setVisible(not compact)
        self.expanded_details.setVisible(not compact)
        self.expanded["cover"].setVisible(compact)
        self.expanded["frame"].setObjectName("playerBar" if compact else "paper")
        self.expanded["title"].setMaximumHeight(26 if compact else 39)
        self.expanded["artist"].setMaximumHeight(23 if compact else 30)
        self.expanded["title"].setStyleSheet("font-size: 15px;" if compact else "font-size: 26px;")
        self.expanded["artist"].setStyleSheet("font-size: 12px;" if compact else "font-size: 18px;")

    def update_theme(self):
        mode = self.library.settings["theme"]
        dark = mode == "dark" or (mode == "system" and QGuiApplication.styleHints().colorScheme() == Qt.ColorScheme.Dark)
        self.colors = DARK if dark else LIGHT
        self.setStyleSheet(stylesheet(self.colors, self.scale))
        for widget, symbol in self.icons:
            widget.setIcon(icon(symbol, "#ffffff" if symbol in ("play", "pause") else self.colors["ink"]))
        self.create_playlist.setIcon(icon("plus", self.colors["ink"]))
        self.search_icon.setIcon(icon("search", self.colors["muted"], 16))
        self.resize_content()
        self.results_list.viewport().update()
        if self.lyrics_panel.timestamps:
            for index in range(self.lyrics_panel.list.count()):
                color = "ink" if index == self.lyrics_panel.active else "muted"
                self.lyrics_panel.list.item(index).setForeground(QColor(self.colors[color]))

    def toggle_sidebar(self):
        self.sidebar.setVisible(not self.sidebar.isVisible())
        self.resize_content()

    def toggle_fullscreen(self):
        self.showNormal() if self.isFullScreen() else self.showFullScreen()

    def navigate(self, name, group=None):
        if not name:
            return
        self.close_player()
        if self.section != name or self.group_key != group:
            self.search.clear()
        self.section = name
        self.group_key = group
        for i in range(self.nav.count()):
            item = self.nav.item(i)
            item.setSelected(item.data(Qt.ItemDataRole.UserRole) == name)
        self.render_library()

    def back_group(self):
        self.group_key = None
        self.search.clear()
        self.search_timer.stop()
        self.render_library()
        self.results_list.verticalScrollBar().setValue(self.group_scroll)

    def clear_search(self):
        self.search.clear()
        self.search.setFocus()

    def find_music(self):
        self.close_player()
        if self.section in ("Settings", "Library Health"):
            self.navigate("Songs")
        if not self.library.tracks:
            return
        self.search.setFocus()
        self.search.selectAll()

    def focus_result(self):
        if self.results_list.count():
            self.results_list.setFocus()
            self.results_list.setCurrentRow(0)

    def escape(self):
        if self.pages.currentWidget() == self.now:
            self.close_player()
        elif self.search.hasFocus() and self.search.text():
            self.clear_search()
        elif self.group_key is not None:
            self.back_group()

    def sort_options(self):
        if self.section == "Albums" and self.group_key is None:
            return ("Title", "Number of Songs")
        if self.section == "Folders" and self.group_key is None:
            return ("Name", "Folder Path", "Number of Songs")
        if self.section in GROUP_SECTIONS and self.group_key is None:
            return ("Name", "Number of Songs")
        if self.section in DISCOVERY or self.current_playlist:
            return ()
        return ("Title", "Artist", "Album", "Date Added", "Quality") + (
            ("Track Number",) if self.group_key is not None else ())

    def sort_key(self):
        return f"{self.section}.tracks" if self.group_key is not None else self.section

    def sort_preference(self):
        if self.group_key is not None:
            default = "Track Number" if self.section == "Albums" else "Date Added"
        elif self.section in GROUP_SECTIONS:
            default = self.sort_options()[0]
        else:
            default = "Date Added"
        return self.library.sorts.get(self.sort_key(), (default, True))

    def show_sort(self):
        field, ascending = self.sort_preference()
        menu = QMenu(self)

        def choose(value, order):
            self.library.sorts[self.sort_key()] = (value, order)
            self.persist()
            self.render_library()

        for option in self.sort_options():
            action = menu.addAction(option, lambda _=False, option=option: choose(option, ascending))
            action.setCheckable(True)
            action.setChecked(option == field)
        order = menu.addMenu("Order")
        for title, value in (("Ascending", True), ("Descending", False)):
            action = order.addAction(title, lambda _=False, value=value: choose(field, value))
            action.setCheckable(True)
            action.setChecked(value == ascending)
        menu.exec(self.sort_button.mapToGlobal(self.sort_button.rect().bottomLeft()))

    def render_library(self):
        if self.section == "Settings":
            self.body.setCurrentWidget(self.settings)
            return
        if self.section == "Library Health":
            self.body.setCurrentWidget(self.health)
            self.render_health()
            return
        if not self.library.tracks and not self.current_playlist:
            self.body.setCurrentWidget(self.empty)
            return
        self.body.setCurrentWidget(self.results)
        query = self.search.text().strip().casefold()
        grouped = self.section in GROUP_SECTIONS
        group_index = groups(self.library.tracks.values(), self.section) if grouped else {}
        group = group_index.get(self.group_key)
        all_groups = grouped and group is None
        playlist = self.current_playlist
        heading = group.title if group else playlist["name"] if playlist else self.section
        self.heading.setText(heading)
        self.group_back.setVisible(bool(group))
        self.playlist_add.setVisible(bool(playlist))
        self.playlist_more.setVisible(bool(playlist))
        self.playlist_add.setText("Edit rules" if playlist and playlist.get("rules") is not None else "Add songs")
        self.library_play.setVisible(bool(playlist or self.section in (*DISCOVERY, "Favorites")))
        self.sort_button.setVisible(bool(self.sort_options()))
        scopes = {
            "Albums": "album", "Artists": "artist’s songs", "Genres": "genre",
            "Composers": "composer’s songs", "Folders": "folder",
        }
        scope = ("Search this playlist" if playlist else "Search this " + scopes[self.section] if group else
                 "Search your library" if self.section == "Songs" else f"Search {self.section.lower()}")
        self.search.setPlaceholderText(scope)
        self.search.setAccessibleName(scope)
        rules = playlist.get("rules") if playlist else None
        if rules is not None:
            active = [f"{key} contains ‘{rules[key]}’" for key in ("artist", "genre") if rules[key]]
            if rules["favorites"]:
                active.append("in Favorites")
            if rules["never"]:
                active.append("no recorded qualified listen")
            self.rules_label.setText(("Matches all rules: " + ", ".join(active) if active else
                                      "All songs in your library") + ". Updates automatically.")
        self.rules_label.setVisible(rules is not None)

        candidates = self.library.tracks
        key, ascending = self.sort_preference()
        if all_groups:
            found = [item for item in group_index.values() if query in f"{item.title} {item.subtitle}".casefold()]
            found.sort(key=lambda item: (
                len(item.paths) if key == "Number of Songs" else
                self.collator.sortKey(item.key if key == "Folder Path" else item.title),
                self.collator.sortKey(item.title), item.key,
            ), reverse=not ascending)
            rows = [(True, item.key, item.title,
                     " · ".join(filter(None, (item.subtitle, song_count(len(item.paths))))), item.paths)
                    for item in found]
            self.visible_paths = []
        else:
            paths = group.paths if group else self.library.section(self.section)
            self.visible_paths = [path for path in paths if query in " ".join(
                candidates[path][key] for key in ("title", "artist", "album", "albumartist", "genre", "composer")
            ).casefold()]
            if not playlist and self.section not in DISCOVERY:
                order = {path: i for i, path in enumerate(candidates)} if key == "Date Added" else {}

                def track_key(path):
                    track = candidates[path]
                    fields = {
                        "Track Number": (track["disc"], track["track"] or float("inf")),
                        "Quality": (track["depth"], track["rate"], track["bitrate"]),
                        "Date Added": order.get(path, 0),
                    }
                    value = fields.get(key)
                    if value is None:
                        value = self.collator.sortKey(track[key.lower()])
                    return value, self.collator.sortKey(track["title"]), path

                self.visible_paths.sort(key=track_key, reverse=not ascending)
            rows = [(False, path, candidates[path]["title"],
                     " · ".join(filter(None, (candidates[path]["artist"], candidates[path]["album"]))), [path])
                    for path in self.visible_paths]
        selected = {item.data(Qt.ItemDataRole.UserRole)[1] for item in self.results_list.selectedItems()}
        scroll = self.results_list.verticalScrollBar().value()
        self.results_list.setUpdatesEnabled(False)
        self.results_list.clear()
        for data in rows:
            item = QListWidgetItem(f"{data[2]} · {data[3]}", self.results_list)
            item.setData(Qt.ItemDataRole.UserRole, data)
            if data[1] in selected:
                item.setSelected(True)
        self.results_list.setSelectionMode(QAbstractItemView.SelectionMode.SingleSelection if all_groups else
                                           QAbstractItemView.SelectionMode.ExtendedSelection)
        self.results_list.verticalScrollBar().setValue(scroll)
        self.results_list.setUpdatesEnabled(True)
        self.count.setText(f"{len(rows)} group" + ("s" if len(rows) != 1 else "") if all_groups else song_count(len(rows)))
        self.results_list.setVisible(bool(rows))
        self.no_results.setVisible(not rows)
        self.library_play.setEnabled(bool(rows))
        if not rows:
            title, hint = "No matching music.", "Try a different title, artist, or album." if query else ""
            if not query:
                if playlist:
                    title = "This playlist is empty."
                elif self.section == "Favorites":
                    title, hint = "Your favorites belong here.", "Tap the heart beside a song to save it."
                elif self.section == "On Repeat":
                    title, hint = "Your repeats start here.", "Keep listening. Your most-played songs will appear here automatically."
            self.no_results_title.setText(title)
            self.no_results_hint.setText(hint)
            self.no_results_clear.setVisible(bool(query))

    def activate_item(self, item):
        if not item:
            return
        is_group, key, *_ = item.data(Qt.ItemDataRole.UserRole)
        if is_group:
            self.group_scroll = self.results_list.verticalScrollBar().value()
            self.navigate(self.section, key)
            self.results_list.scrollToTop()
        else:
            self.play_visible(key)

    def selected_paths(self):
        selected = {item.data(Qt.ItemDataRole.UserRole)[1] for item in self.results_list.selectedItems()
                    if not item.data(Qt.ItemDataRole.UserRole)[0]}
        return [path for path in self.visible_paths if path in selected]

    def play_visible(self, path=None):
        if self.visible_paths:
            path = path if isinstance(path, str) else self.visible_paths[0]
            self.library.queue.reset(self.visible_paths, path)
            self.clear_feedback()
            self.player.start(self.library.queue.index)

    def open_player(self):
        if self.player.track and self.pages.currentWidget() != self.now:
            self.pages.setCurrentWidget(self.now)
            self.resize_content()
            self.lyrics_panel.resume_follow()

    def close_player(self):
        self.pages.setCurrentWidget(self.library_page)

    def browse_album(self):
        if self.player.track:
            self.navigate("Albums", repr(album_key(self.player.track)))

    def browse_artist(self, target=None):
        if not self.player.track:
            return
        names = artists(self.player.track["artist"])
        if len(names) == 1:
            self.navigate("Artists", names[0].casefold())
            return
        menu = QMenu(self)
        for name in names:
            menu.addAction(name, lambda _=False, name=name: self.navigate("Artists", name.casefold()))
        widget = self.expanded["artist"] if self.pages.currentWidget() == self.now else self.bottom["artist"]
        menu.exec(widget.mapToGlobal(widget.rect().bottomLeft()))

    def update_player(self):
        track = self.player.track
        title = track["title"] if track else "No song selected"
        artist = track["artist"] if track else "Add music to begin"
        path = track["path"] if track else None
        picture = self.artwork(path) if path else None
        for bar in (self.bottom, self.expanded):
            bar["title"].setText(title)
            bar["title"].setToolTip(title)
            bar["artist"].setText(artist)
            bar["artist"].setToolTip(artist)
            bar["cover"].pixmap = picture
            bar["cover"].update()
            bar["play"].setVisible(not self.player.playing)
            bar["pause"].setVisible(self.player.playing)
            bar["pause"].setEnabled(bool(track))
            bar["play"].setEnabled(bool(track or self.visible_paths or self.library.queue.current))
            bar["slider"].setEnabled(bool(track))
            bar["favorite"].setEnabled(bool(track))
            bar["favorite"].setText("♥" if path in self.library.favorites else "♡")
            bar["sleep"].setEnabled(bool(track))
            bar["sleep"].setToolTip("Sleep timer is active" if self.player.sleep_until else "Sleep Timer")
        self.expanded_art.pixmap = picture
        self.expanded_art.update()
        if track:
            quality = [track["codec"]]
            if track["depth"]:
                quality.append(f"{track['depth']} bit")
            if track["rate"]:
                quality.append(f"{track['rate']/1000:g} kHz")
            if track["bitrate"]:
                quality.append(f"{round(track['bitrate']/1000):,} kbps")
            self.expanded_details.setText("  ·  ".join(quality))
        else:
            self.expanded_details.clear()
        self.update_clock(self.player.position)
        self.update_queue()
        self.results_list.viewport().update()
        if self.lyric_target != path:
            self.lyric_target = path
            self.load_lyrics()

    def update_clock(self, position):
        track = self.player.track
        duration = track["duration"] if track else 0
        for bar in (self.bottom, self.expanded):
            bar["elapsed"].setText(time_label(position))
            bar["duration"].setText(time_label(duration))
            if not bar["slider"].isSliderDown():
                bar["slider"].setValue(round(position * 10000 / duration) if duration > 0 else 0)
        self.lyrics_panel.update_position(position)

    def key_seek(self, slider):
        if not slider.isSliderDown():
            self.seek_from(slider)

    def seek_from(self, slider):
        if self.player.track:
            self.player.seek(slider.sliderPosition() / 10000 * self.player.track["duration"])

    def keyboard_play(self):
        if not isinstance(QApplication.focusWidget(), QLineEdit):
            self.toggle_play()

    def toggle_play(self):
        if not self.player.track and not self.library.queue.current and self.visible_paths:
            self.play_visible()
        else:
            self.player.toggle()

    def sleep_menu(self):
        menu = QMenu(self)
        if self.player.sleep_until:
            remaining = max(0, self.player.sleep_until - time.monotonic())
            menu.addAction("Pausing in " + time_label(remaining)).setEnabled(False)
            menu.addAction("Cancel timer", lambda: self.set_sleep(None))
            menu.addSeparator()
        for minutes in (5, 10, 15, 20, 30, 45, 60, 90):
            menu.addAction(f"{minutes} minutes", lambda _=False, minutes=minutes: self.set_sleep(minutes))
        widget = self.expanded["sleep"] if self.pages.currentWidget() == self.now else self.bottom["sleep"]
        menu.exec(widget.mapToGlobal(widget.rect().topLeft()))

    def set_sleep(self, minutes):
        self.player.sleep_until = None if minutes is None else time.monotonic() + minutes * 60
        self.update_player()

    def mute(self):
        volume = self.library.settings["volume"]
        if volume:
            self.unmuted_volume = volume
        self.set_setting("volume", 0 if volume else getattr(self, "unmuted_volume", 100))

    def set_setting(self, key, value):
        if self.library.settings[key] == value:
            return
        self.library.settings[key] = value
        self.save_timer.start()
        if key in ("size", "theme"):
            self.update_theme()
            self.rebuild_sidebar()
            self.render_library()
        elif key == "online_lyrics":
            self.load_lyrics()
        elif key == "volume":
            if self.media:
                self.media.update()
            for bar in (self.bottom, self.expanded):
                bar["volume"].blockSignals(True)
                bar["volume"].setValue(value)
                bar["volume"].blockSignals(False)
            if self.player.audio:
                with suppress(RuntimeError):
                    self.player.audio.set("volume", value)
        elif key == "match_rate" and self.player.track and self.player.loaded:
            playing = self.player.playing
            self.player.stop()
            self.player.select(self.library.current, self.player.entry, self.player.position,
                               autoplay=playing, continuing=True)
        elif key in ("mono", "eq", "gains", "auto_preamp", "preamp") and self.player.audio:
            with suppress(RuntimeError):
                self.player.apply_audio()

    def favorite_current(self):
        if self.player.track:
            self.toggle_favorite(self.library.current)

    def toggle_favorite(self, path):
        if path in self.library.favorites:
            self.library.favorites.remove(path)
        else:
            self.library.favorites.add(path)
        self.persist()
        self.update_player()
        if self.section in ("Favorites", "Forgotten Favorites") or self.current_playlist:
            self.render_library()

    def history_changed(self):
        self.persist()
        if self.section in DISCOVERY or self.current_playlist:
            self.render_library()

    def shuffle(self):
        self.player.consume()
        queue = self.library.queue
        queue.shuffled = not queue.shuffled
        queue.shuffle_tail()
        self.player.schedule()
        self.update_queue()
        self.persist()

    def repeat(self):
        self.player.consume()
        self.library.queue.repeat = not self.library.queue.repeat
        self.player.schedule()
        self.update_queue()
        self.persist()

    def update_queue(self):
        if media := getattr(self, "media", None):
            media.update()
        queue = self.library.queue
        for bar in (self.bottom, self.expanded):
            bar["shuffle"].setChecked(queue.shuffled)
            bar["repeat"].setChecked(queue.repeat)
            count = len(queue.upcoming)
            bar["queue_count"].setText(str(count) if count <= 99 else "99+")
            bar["queue_count"].setVisible(count > 0)
            bar["queue"].setToolTip(f"Queue · {song_count(count)} up next")
            bar["next"].setEnabled(bool(queue.upcoming))
            bar["previous"].setEnabled(bool(self.player.track))
        if self.queue_refresh:
            self.queue_refresh()

    def edit_queue(self, operation, message=None):
        self.player.consume()
        queue = self.library.queue
        self.queue_undo = Queue({
            "entries": [list(item) for item in queue.entries],
            "index": queue.index, "shuffled": queue.shuffled, "order": list(queue.order), "repeat": queue.repeat,
        })
        operation(queue)
        self.player.schedule()
        self.update_queue()
        self.persist()
        if message:
            self.statusBar().showMessage(message, 8000)
        self.feedback_timer.start()

    def undo_queue(self):
        if self.queue_undo is None:
            return
        current = self.library.queue.current
        undo = self.queue_undo
        if current and current not in undo.entries:
            self.clear_feedback()
            return
        if current:
            undo.index = undo.entries.index(current)
        self.library.queue = undo
        self.clear_feedback()
        self.player.schedule()
        self.persist()

    def clear_feedback(self):
        self.queue_undo = None
        self.update_queue()

    def playlist_action(self):
        if self.current_playlist.get("rules") is None:
            self.playlist_picker(self.section)
        else:
            self.playlist_editor(self.section, True)

    def show_playlist_menu(self):
        menu = QMenu(self)
        self.playlist_menu(menu, self.section)
        menu.exec(self.playlist_more.mapToGlobal(self.playlist_more.rect().bottomLeft()))

    def sidebar_context(self, location):
        item = self.nav.itemAt(location)
        key = item.data(Qt.ItemDataRole.UserRole) if item else None
        if key in self.library.playlists:
            menu = QMenu(self)
            self.playlist_menu(menu, key)
            menu.exec(self.nav.viewport().mapToGlobal(location))

    def song_context(self, location):
        item = self.results_list.itemAt(location)
        if not item:
            return
        group, path, _, _, paths = item.data(Qt.ItemDataRole.UserRole)
        menu = QMenu(self)
        if group:
            if self.section != "Albums":
                return
            menu.addAction("Edit Album Info…", lambda: self.edit_tags(paths)).setEnabled(
                not self.mutating and any(Path(item).suffix.lower() in WRITABLE for item in paths))
            menu.addAction("Find Album Cover…", lambda: self.find_cover(paths[0])).setEnabled(not self.mutating)
            menu.addAction("Choose Album Cover…", lambda: self.choose_cover(paths[0])).setEnabled(not self.mutating)
        else:
            if not item.isSelected():
                self.results_list.clearSelection()
                item.setSelected(True)
            self.populate_song_menu(menu, self.selected_paths() or [path])
        menu.exec(self.results_list.viewport().mapToGlobal(location))

    def add_playlist_songs(self, playlist_id, paths):
        playlist = self.library.playlists[playlist_id]
        playlist["paths"] = list(dict.fromkeys(playlist["paths"] + paths))
        self.persist()
        self.render_library()

    def populate_song_menu(self, menu, paths):
        title = self.library.tracks[paths[0]]["title"] if len(paths) == 1 else song_count(len(paths))
        menu.addAction("Play Next", lambda: self.edit_queue(
            lambda queue: queue.add(paths, True, self.library.current), f"Playing next · {title}"))
        menu.addAction("Add to Queue", lambda: self.edit_queue(
            lambda queue: queue.add(paths, False, self.library.current), f"Added to queue · {title}"))
        playlists = menu.addMenu("Add to playlist")
        playlists.addAction("New playlist…", lambda: self.playlist_editor(paths=paths))
        for key, playlist in self.library.playlists.items():
            if playlist.get("rules") is None:
                playlists.addAction(playlist["name"], lambda _=False, key=key: self.add_playlist_songs(key, paths))
        menu.addSeparator()
        if self.current_playlist and self.current_playlist.get("rules") is None:
            playlist = self.current_playlist

            def remove():
                playlist["paths"] = [path for path in playlist["paths"] if path not in paths]
                self.persist()
                self.render_library()

            menu.addAction("Remove from Playlist", remove)
            if len(paths) == 1:
                def move(offset):
                    index = playlist["paths"].index(paths[0])
                    other = index + offset
                    if 0 <= other < len(playlist["paths"]):
                        playlist["paths"][index], playlist["paths"][other] = playlist["paths"][other], playlist["paths"][index]
                        self.persist()
                        self.render_library()

                menu.addAction("Move Up", lambda: move(-1))
                menu.addAction("Move Down", lambda: move(1))
        menu.addAction("Edit Song Info…", lambda: self.edit_tags(paths)).setEnabled(
            not self.mutating and any(Path(path).suffix.lower() in WRITABLE for path in paths))
        if len(paths) == 1:
            path = paths[0]
            menu.addAction("Song Details…", lambda: self.show_details(path))
            menu.addAction("Show in File Manager", lambda: self.reveal_file(path))
            menu.addAction("Choose Album Cover…", lambda: self.choose_cover(path)).setEnabled(not self.mutating)
            menu.addAction("Find Album Cover…", lambda: self.find_cover(path)).setEnabled(not self.mutating)
            menu.addSeparator()
            menu.addAction("Delete Song…", lambda: self.delete_song(path)).setEnabled(not self.mutating and not self.import_job)

    def reveal_file(self, path):
        if QGuiApplication.platformName() == "windows":
            from PySide6.QtCore import QProcess
            if QProcess.startDetached("explorer.exe", ["/select,", str(Path(path))])[0]:
                return
        QDesktopServices.openUrl(QUrl.fromLocalFile(str(Path(path).parent)))

    def delete_song(self, path):
        track = self.library.tracks[path]
        if not self.confirm("Permanently delete song?",
                            f"Delete “{track['title']}”?\n\nThis permanently deletes the audio file "
                            f"and removes it from your library and playlists.\n\n{path}"):
            return
        try:
            if self.library.current == path:
                self.player.release_source()
            Path(path).unlink()
        except OSError as error:
            self.show_message(str(error))
            return
        if self.library.current == path:
            self.library.current = None
            self.library.position = 0
        self.library.remove(path)
        self.clear_feedback()
        self.player.schedule()
        self.persist()
        self.render_library()
        self.update_player()

    def add_music(self):
        menu = QMenu(self)
        menu.addAction("Add Files…", self.choose_files)
        menu.addAction("Add Folder…", self.choose_folder)
        menu.exec(self.import_button.mapToGlobal(self.import_button.rect().bottomLeft()))

    def choose_files(self):
        formats = " ".join("*" + key for key in CODECS)
        files, _ = QFileDialog.getOpenFileNames(self, "Add Music", "", f"Audio files ({formats});;All files (*)")
        if files:
            self.import_paths(files)

    def choose_folder(self):
        folder = QFileDialog.getExistingDirectory(self, "Add Folder")
        if folder:
            self.import_paths([folder])

    def dragEnterEvent(self, event):
        if not self.import_job and not self.mutating and any(url.isLocalFile() for url in event.mimeData().urls()):
            event.acceptProposedAction()

    def dropEvent(self, event):
        if self.import_job or self.mutating:
            return
        paths = [url.toLocalFile() for url in event.mimeData().urls() if url.isLocalFile()]
        if paths:
            event.acceptProposedAction()
            self.import_paths(paths)

    def scan_folders(self, automatic=False):
        roots = [root for root in self.library.roots if Path(root).is_dir()]
        if roots:
            self.import_paths(roots, rescan=True, quiet=automatic)
        elif self.isVisible() and not automatic:
            self.statusBar().showMessage("Add a music folder to scan for new songs.", 5000)

    def import_paths(self, paths, rescan=False, quiet=False):
        if self.import_job or self.mutating:
            return
        roots = []
        for item in paths:
            path = Path(item).resolve()
            roots.append(path if path.is_dir() else path.parent)
        known = {key: item["signature"] for key, item in self.library.tracks.items()}
        self.import_button.setEnabled(False)
        self.scan_button.setEnabled(False)

        def complete(result):
            changed, failures = result
            self.library.add_tracks(changed)
            watched = set(map(Path, self.library.roots)).union(roots)
            self.library.roots = sorted(str(path) for path in watched if watched.isdisjoint(path.parents))
            if self.library.current is None and self.library.tracks:
                current = next(iter(self.library.tracks))
                if not self.library.queue.current:
                    self.library.queue.reset(list(self.library.tracks), current)
                self.library.current = self.library.queue.current[1]
                self.player.entry = self.library.queue.current[0]
            if changed:
                self.reset_art()
            self.persist()
            self.render_library()
            self.update_player()
            if failures and not quiet:
                self.show_message("\n".join(failures[:12]) + (f"\n… and {len(failures) - 12} more" if len(failures) > 12 else ""))
            elif not quiet or changed:
                self.statusBar().showMessage("Scan complete" if rescan else f"Added {song_count(len(changed))}", 3500)

        def finished():
            self.import_job = None
            self.import_button.setEnabled(True)
            self.scan_button.setEnabled(True)

        self.import_job = self.run_job(lambda cancel, progress: scan(paths, known, self.tags, cancel, progress),
                                       complete, finished=finished,
                                       progress=None if quiet else self.statusBar().showMessage)

    def run_job(self, work, success, failure=None, finished=None, progress=None):
        job = Job(work)
        key = id(job)
        self.jobs[key] = job

        def done():
            self.jobs.pop(key, None)
            if finished:
                finished()

        return job.start(success, failure or self.show_message, done, progress)

    def file_edits(self, paths, editor, reason, on_complete=None):
        if self.mutating or self.import_job:
            self.show_message("Wait for the current library update to finish.")
            return
        self.mutating = True
        active = self.library.current
        resume = (self.player.position, self.player.playing) if (
            active in paths and (self.player.loaded or self.player.loading)) else None
        if resume:
            self.player.release_source()
        dialog = QProgressDialog(reason, "Cancel Update", 0, len(paths), self)
        dialog.setWindowTitle(reason)
        dialog.setAutoClose(False)
        dialog.setWindowModality(Qt.WindowModality.WindowModal)
        dialog.setMinimumDuration(0)
        dialog.show()
        edited, failures = [], []

        def work(cancel, progress):
            for index, path in enumerate(paths, 1):
                if cancel.is_set():
                    break
                progress(f"{index} / {len(paths)}   {Path(path).name}")
                try:
                    atomic_edit(path, editor)
                    edited.append(read_track(path, self.tags))
                except (OSError, RuntimeError, ValueError) as error:
                    failures.append(f"{Path(path).name} · {error}")

        def finished():
            self.mutating = False
            cancelled = dialog.wasCanceled()
            dialog.hide()
            self.library.add_tracks(edited)
            self.reset_art()
            updated = [track["path"] for track in edited]
            if on_complete:
                on_complete(updated)
            self.persist()
            self.render_library()
            if resume and self.library.current == active:
                self.player.select(active, self.player.entry, resume[0], autoplay=resume[1], continuing=True)
            self.update_player()
            if failures or cancelled or len(updated) < len(paths):
                remaining = len(paths) - len(updated) - len(failures)
                self.show_message(f"Updated {len(updated)} · Failed {len(failures)} · Unattempted {remaining}\n" +
                                  "\n".join(failures))
            else:
                self.statusBar().showMessage(f"Updated {song_count(len(updated))}", 4000)
            dialog.deleteLater()

        def progress(text):
            dialog.setLabelText(text)
            dialog.setValue(int(text.split(" ", 1)[0]) - 1)

        job = self.run_job(work, lambda _: None, finished=finished, progress=progress)
        dialog.canceled.connect(job.cancelled.set)

    @staticmethod
    def cover_image(data, size=None):
        if not data:
            return QPixmap()
        buffer = QBuffer()
        buffer.setData(data)
        buffer.open(QIODevice.OpenModeFlag.ReadOnly)
        reader = QImageReader(buffer)
        dimensions = reader.size()
        if not dimensions.isValid() or max(dimensions.width(), dimensions.height()) > 8192:
            return QPixmap()
        if size:
            reader.setScaledSize(dimensions.scaled(size, size, Qt.AspectRatioMode.KeepAspectRatio))
        return QPixmap.fromImage(reader.read())

    def reset_art(self):
        self.art_revision += 1
        self.art_cache.clear()
        self.pending_art.clear()
        self.results_list.viewport().update()

    def artwork(self, path, thumbnail=False):
        key = path, thumbnail
        if key in self.art_cache:
            self.art_cache.move_to_end(key)
            return self.art_cache[key]
        if key in self.pending_art or (thumbnail and len(self.pending_art) >= 16):
            return None
        track = self.library.tracks.get(path)
        if not track:
            return None
        self.pending_art.add(key)
        version = self.art_revision
        filename = self.library.covers.get(repr(album_key(track)))

        def get_art(*_):
            if filename:
                image = self.library.path.parent / "covers" / Path(filename).name
                if image.is_file() and image.stat().st_size <= MAX_IMAGE:
                    return image.read_bytes()
            return self.tags.read_cover(path)

        def done(data):
            if version != self.art_revision:
                return
            self.pending_art.discard(key)
            self.art_cache[key] = self.cover_image(data, 128 if thumbnail else 1050)
            if len(self.art_cache) > 180:
                self.art_cache.popitem(last=False)
            self.results_list.viewport().update()
            if not thumbnail and path == self.library.current:
                self.update_player()

        self.run_job(get_art, done, lambda _: done(None))
        return None

    def now_art_menu(self):
        if not self.player.track:
            return
        menu = QMenu(self)
        path = self.library.current
        menu.addAction("Song Details…", lambda: self.show_details(path))
        menu.addAction("Choose Album Cover…", lambda: self.choose_cover(path))
        menu.addAction("Find Album Cover…", lambda: self.find_cover(path))
        menu.exec(self.expanded_art.mapToGlobal(self.expanded_art.rect().bottomLeft()))

    def choose_cover(self, path):
        selection, _ = QFileDialog.getOpenFileName(self, "Choose Album Cover", "", "Cover images (*.jpg *.jpeg *.png)")
        if selection:
            try:
                file = Path(selection)
                if file.stat().st_size > MAX_IMAGE:
                    raise OSError("Cover images must be 16 MB or smaller.")
                self.apply_cover(path, file.read_bytes())
            except OSError as error:
                self.show_message(str(error))

    def apply_cover(self, path, data):
        import hashlib

        if not (data.startswith(b"\x89PNG\r\n\x1a\n") or data.startswith(b"\xff\xd8")):
            self.show_message("Choose a JPEG or PNG cover image.")
            return
        if len(data) > MAX_IMAGE or self.cover_image(data, 1050).isNull():
            self.show_message("The cover could not be read. Images must be 16 MB or smaller, with dimensions up to 8192 pixels.")
            return
        key = album_key(self.library.tracks[path])
        directory = self.library.path.parent / "covers"
        name = hashlib.sha256(repr(key).encode()).hexdigest() + ".cover"
        try:
            directory.mkdir(parents=True, exist_ok=True)
            temp = directory / (name + ".tmp")
            temp.write_bytes(data)
            temp.replace(directory / name)
        except OSError as error:
            self.show_message(str(error))
            return
        self.library.covers[repr(key)] = name
        self.reset_art()
        self.persist()
        self.update_player()
        if self.library.settings["embed_covers"]:
            tracks = [item for item, track in self.library.tracks.items() if album_key(track) == key
                      and Path(item).suffix.lower() in WRITABLE]
            if tracks:
                self.file_edits(tracks, lambda file: bool(self.tags.write_cover(file, data)), "Writing album cover")

    def load_lyrics(self):
        track = self.player.track
        if not track:
            self.display_lyrics("")
            return
        path = track["path"]
        state = self.library.lyrics.get(path)
        revision = self.lyric_revisions.get(path, 0)
        self.display_lyrics(state.get("text", "") if state else "")

        def receive(text):
            if self.library.current != path or self.lyric_revisions.get(path, 0) != revision:
                return
            source = "Unsaved changes" if state and state["kind"] == "draft" else ""
            self.display_lyrics(text, source)
            if self.library.settings["online_lyrics"] and state is None and not parse_lyrics(text):
                self.find_lyrics(path, explicit=False, local=text)

        self.run_job(lambda *_: local_lyrics(path, state, self.tags), receive)

    def display_lyrics(self, text, source=""):
        self.displayed_lyrics = text
        self.lyrics_panel.set_text(text, source)

    def find_lyrics(self, path, explicit=True, local=""):
        track = self.library.tracks[path]
        key = (track["title"], track["artist"], track["album"], round(track["duration"]))
        request = path, explicit
        if request in self.lyric_requests:
            return
        revision = self.lyric_revisions.get(path, 0)

        def receive(text):
            self.lyric_cache[key] = text
            self.lyric_cache.move_to_end(key)
            if len(self.lyric_cache) > 256:
                self.lyric_cache.popitem(last=False)
            if self.lyric_revisions.get(path, 0) != revision or path not in self.library.tracks:
                return
            if text and (explicit or (self.library.settings["online_lyrics"] and (not local or parse_lyrics(text)))):
                self.stage_lyrics(path, text, "Online draft")
            elif explicit:
                self.statusBar().showMessage("No matching lyrics were found.", 4000)

        if key in self.lyric_cache:
            receive(self.lyric_cache[key])
            return
        self.lyric_requests.add(request)
        self.run_job(lambda *_: online_lyrics(track), receive,
                     self.show_message if explicit else lambda _: None,
                     lambda: self.lyric_requests.discard(request))

    def stage_lyrics(self, path, text, source="Draft"):
        self.lyric_revisions[path] = self.lyric_revisions.get(path, 0) + 1
        previous = self.library.lyrics.get(path) or {}
        mode = previous.get("mode") if previous.get("kind") == "draft" else previous.get("kind")
        self.library.lyrics[path] = {"kind": "draft", "text": text, "mode": mode}
        self.persist()
        if self.library.current == path:
            self.display_lyrics(text, source)

    def lyrics_menu(self):
        path = self.library.current
        if path not in self.library.tracks:
            return
        writable = Path(path).suffix.lower() in WRITABLE and not self.mutating
        state = self.library.lyrics.get(path)
        menu = QMenu(self)
        menu.addAction("Import Lyrics…", lambda: self.import_lyrics(path))
        menu.addAction("Find Online", lambda: self.find_lyrics(path))
        text = self.displayed_lyrics
        menu.addAction("Write Lyrics to File", lambda: self.write_lyrics(path, text)).setEnabled(bool(writable and text))
        menu.addAction("Discard Lyrics Changes", lambda: self.discard_lyrics(path)).setEnabled(
            bool(state and state["kind"] == "draft"))
        menu.addAction("Delete Lyrics…", lambda: self.write_lyrics(path, None)).setEnabled(bool(writable and text))
        menu.exec(self.lyrics_action.mapToGlobal(self.lyrics_action.rect().bottomLeft()))

    def import_lyrics(self, path):
        file, _ = QFileDialog.getOpenFileName(self, "Import Lyrics", "", "Lyrics (*.lrc *.txt)")
        if file:
            try:
                self.stage_lyrics(path, read_lyrics_file(file))
            except (OSError, UnicodeError) as error:
                self.show_message(str(error))

    def discard_lyrics(self, path):
        self.lyric_revisions[path] = self.lyric_revisions.get(path, 0) + 1
        state = self.library.lyrics.pop(path, None)
        if state and state.get("mode"):
            self.library.lyrics[path] = {"kind": state["mode"]}
        self.persist()
        self.load_lyrics()

    def write_lyrics(self, path, text):
        label_text = "Delete Lyrics" if text is None else "Write Lyrics to File"
        question = ("Delete the embedded lyrics and clear the lyrics in Still?" if text is None else
                    "Replace the embedded lyrics in the original audio file?")
        if not self.confirm(label_text, question + f"\n\n{path}"):
            return

        def complete(updated):
            if path in updated:
                self.lyric_revisions[path] = self.lyric_revisions.get(path, 0) + 1
                self.library.lyrics[path] = {"kind": "cleared" if text is None else "written"}
                if self.library.current == path:
                    self.load_lyrics()

        self.file_edits([path], lambda file: self.tags.write_lyrics(file, text), label_text, complete)

    def persist(self):
        try:
            self.library.save()
        except OSError as error:
            self.show_message(f"Could not save the library. {error}")

    def show_message(self, message):
        self.message = message
        self.message_button.setVisible(bool(message))
        self.statusBar().showMessage(message.splitlines()[0] if message else "", 6500)

    def read_message(self):
        QMessageBox.information(self, "Still Music", self.message)
        self.show_message("")

    def closeEvent(self, event):
        if self.mutating:
            self.statusBar().showMessage("Finish or cancel the file update before quitting.", 4000)
            event.ignore()
            return
        for job in tuple(self.jobs.values()):
            job.cancelled.set()
        if self.media:
            self.media.close()
        self.player.close()
        self.persist()
        super().closeEvent(event)

"""Appearance, playback, lyrics and library health views."""

from PySide6.QtCore import Qt
from PySide6.QtWidgets import QCheckBox, QComboBox, QListWidget, QScrollArea, QSlider, QWidget

from .native import FREQUENCIES, PRESETS
from .services import check_health
from .widgets import button, column, frame, label, row


class Settings:
    def settings_page(self):
        page = QScrollArea(widgetResizable=True)
        scroll_body = QWidget()
        scroll_body.setObjectName("paper")
        outer = column(spacing=12)
        outer.setContentsMargins(24, 20, 24, 24)

        def heading(title):
            outer.addSpacing(8)
            outer.addWidget(label(title, "heading"))

        def card(title, description, control=None):
            box = column(label(title, "settingTitle"), label(description, "muted", True), spacing=5)
            content = row(spacing=16)
            content.setContentsMargins(18, 14, 18, 14)
            content.addLayout(box, 1)
            if control:
                content.addWidget(control)
            outer.addWidget(frame("card", content))

        def toggle(key, title, description):
            check = QCheckBox()
            check.setAccessibleName(title)
            check.setChecked(self.library.settings[key])
            check.toggled.connect(lambda checked: self.set_setting(key, checked))
            card(title, description, check)

        heading("Appearance")
        size = QSlider(Qt.Orientation.Horizontal)
        size.setRange(85, 130)
        size.setValue(self.library.settings["size"])
        size.setFixedWidth(128)
        size.setAccessibleName("Text size")
        percent = label(f"{size.value()}%", "mono")
        size.valueChanged.connect(lambda value: percent.setText(f"{value}%"))
        size.valueChanged.connect(lambda value: self.set_setting("size", value))
        card("Text size", "Adjust text in the library, sidebar and Settings.", frame("", row(size, percent)))

        theme = QComboBox()
        for text, key in (("System", "system"), ("Light", "light"), ("Dark", "dark")):
            theme.addItem(text, key)
        theme.setCurrentIndex(max(0, theme.findData(self.library.settings["theme"])))
        theme.setAccessibleName("Theme")
        theme.currentIndexChanged.connect(lambda _: self.set_setting("theme", theme.currentData()))
        card("Theme", "Choose your appearance", theme)

        heading("Playback")
        toggle("match_rate", "Match output sample rate",
               "Request the song’s rate using exclusive output when the audio device supports it. Other apps may lose access while Still is playing.")
        toggle("mono", "Mono audio", "Play the same mix on the left and right.")
        outer.addWidget(self.equalizer())
        heading("Lyrics")
        toggle("smooth", "Smooth lyric scrolling", "Glide between synced lyric lines.")
        toggle("online_lyrics", "Find lyrics online",
               "When local lyrics are missing or unsynced, search LRCLIB by title and artist. Synced results can replace plain lyrics in the player.")
        heading("Artwork")
        toggle("embed_covers", "Write covers into files",
               "Also write a chosen album cover into that album’s FLAC, MP3 and M4A files.")
        outer.addWidget(label(
            "LRCLIB receives the search metadata and normal connection information, including your IP address. "
            "Uploads and search results stay in the app until you choose Write lyrics to file.", "muted", True))
        outer.addStretch()
        scroll_body.setLayout(outer)
        page.setWidget(scroll_body)
        return page

    def equalizer(self):
        settings = self.library.settings
        controls = column(spacing=12)
        controls.setContentsMargins(18, 14, 18, 14)
        enabled = QCheckBox()
        enabled.setChecked(settings["eq"])
        enabled.setAccessibleName("Equalizer")
        enabled.toggled.connect(lambda value: self.set_setting("eq", value))
        controls.addLayout(row(label("Equalizer", "settingTitle"), None, enabled))
        controls.addWidget(label("10 bands · ±12 dB", "muted"))
        presets = QComboBox()
        presets.addItems(["Custom", *PRESETS])
        presets.setAccessibleName("Equalizer preset")
        bands = []
        grid = row(spacing=10)
        for index, frequency in enumerate(FREQUENCIES):
            display = f"{frequency / 1000:g}k" if frequency >= 1000 else str(frequency)
            amount = label(f"{settings['gains'][index]:g}", "mono")
            amount.setAlignment(Qt.AlignmentFlag.AlignCenter)
            slider = QSlider(Qt.Orientation.Vertical)
            slider.setRange(-12, 12)
            slider.setValue(settings["gains"][index])
            slider.setFixedHeight(100)
            slider.setAccessibleName(f"{frequency} Hz gain")
            caption = label(display, "mono")
            caption.setAlignment(Qt.AlignmentFlag.AlignCenter)
            band = column(amount, slider, caption, spacing=5)
            band.setAlignment(slider, Qt.AlignmentFlag.AlignHCenter)
            grid.addLayout(band, 1)
            bands.append(slider)

            def change(value, index=index, amount=amount):
                amount.setText(f"{value:+d}" if value else "0")
                gains = list(settings["gains"])
                gains[index] = value
                self.set_setting("gains", gains)
                identify()
                update_preamp()

            slider.valueChanged.connect(change)
        strip = QScrollArea(widgetResizable=True)
        strip.setVerticalScrollBarPolicy(Qt.ScrollBarPolicy.ScrollBarAlwaysOff)
        inner = frame("", grid)
        inner.setMinimumWidth(388)
        strip.setWidget(inner)
        strip.setFixedHeight(166)

        auto = QCheckBox("Automatic preamp")
        auto.setChecked(settings["auto_preamp"])
        preamp = QSlider(Qt.Orientation.Horizontal)
        preamp.setAccessibleName("Preamp gain")
        preamp.setRange(-12, 12)
        preamp.setValue(settings["preamp"])
        preamp_amount = label("", "mono")

        def update_preamp():
            gain = -max(0, *settings["gains"]) if auto.isChecked() else settings["preamp"]
            preamp_amount.setText(f"{gain:+g} dB" if gain else "0 dB")
            preamp.setEnabled(not auto.isChecked())

        def change_auto(value):
            self.set_setting("auto_preamp", value)
            update_preamp()

        def change_preamp(value):
            self.set_setting("preamp", value)
            update_preamp()

        def identify():
            current = next((key for key, values in PRESETS.items() if settings["gains"] == values), "Custom")
            presets.blockSignals(True)
            presets.setCurrentText(current)
            presets.blockSignals(False)

        def apply_preset(name):
            if name not in PRESETS:
                return
            for value, slider in zip(PRESETS[name], bands):
                slider.setValue(value)
            identify()

        def reset():
            apply_preset("Flat")
            preamp.setValue(0)
            auto.setChecked(True)

        presets.textActivated.connect(apply_preset)
        auto.toggled.connect(change_auto)
        preamp.valueChanged.connect(change_preamp)
        identify()
        update_preamp()
        controls.addLayout(row(presets, None, button("Reset", reset)))
        controls.addWidget(strip)
        controls.addLayout(row(auto, preamp, preamp_amount))
        return frame("card", controls)

    def health_page(self):
        self.health_status = label("", "muted", True)
        self.health_list = QListWidget()
        self.health_scan = button("Scan Songs", lambda: self.start_health(False))
        self.health_full = button("Full Rescan", lambda: self.start_health(True))
        self.health_cancel = button("Cancel Scan", self.cancel_health)
        actions = row(self.health_scan, self.health_full, self.health_cancel, None)
        layout = column(label("Library Health", "heading"), label(
            "Check that your songs are available and can be decoded from start to finish.", "muted", True),
            spacing=12)
        layout.setContentsMargins(22, 16, 22, 16)
        layout.addLayout(actions)
        layout.addWidget(self.health_status)
        layout.addWidget(self.health_list, 1)
        self.render_health()
        return frame("paper", layout)

    def render_health(self):
        summary = self.library.health
        total = len(self.library.tracks)
        problems = [(path, summary[path][1]) for path in self.library.tracks if path in summary and summary[path][1]]
        checked = sum(path in summary for path in self.library.tracks)
        self.health_status.setText(f"{checked} of {total} songs checked · {len(problems)} need attention")
        self.health_list.clear()
        for path, problem in problems:
            self.health_list.addItem(f"{self.library.tracks[path]['title']} — {problem}\n{path}")
        self.health_scan.setEnabled(bool(total and not self.health_job))
        self.health_scan.setText("Scan Again" if checked else "Scan Songs")
        self.health_full.setEnabled(bool(total and not self.health_job))
        self.health_cancel.setVisible(self.health_job is not None)

    def start_health(self, full):
        if self.health_job:
            return
        paths = list(self.library.tracks)
        cache = dict(self.library.health)

        def save(results):
            self.library.health.update({key: value for key, value in results.items() if key in self.library.tracks})
            self.persist()

        def finished():
            self.health_job = None
            self.render_health()

        self.health_job = self.run_job(
            lambda cancel, progress: check_health(paths, cache, full, cancel, progress),
            save, finished=finished, progress=self.health_status.setText)
        self.render_health()

    def cancel_health(self):
        if self.health_job:
            self.health_job.cancelled.set()
            self.health_status.setText("Cancelling…")

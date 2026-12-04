"""Visual components that mirror the macOS desktop layout."""

from bisect import bisect_right

from PySide6.QtCore import Qt, QRectF, QSize, QVariantAnimation
from PySide6.QtGui import QColor, QFont, QIcon, QPainter, QPainterPath, QPen, QPixmap
from PySide6.QtWidgets import (
    QAbstractItemView, QFrame, QHBoxLayout, QLabel, QListWidget, QListWidgetItem,
    QPushButton, QSlider, QStyle, QStyledItemDelegate, QVBoxLayout, QWidget,
)

from .library import parse_lyrics, time_label

LIGHT = {
    "paper": "#fafafa", "sidebar": "#ebedf2", "bar": "#f2f5f7", "surface": "#ffffff",
    "ink": "#1f1f1f", "muted": "#6e6e6e", "accent": "#4d4d4d", "selected": "#dbdbdb",
    "line": "#e0e0e0", "blue": "#3a6ba9",
}
DARK = {
    "paper": "#000000", "sidebar": "#1a1c21", "bar": "#1a1b1c", "surface": "#131313",
    "ink": "#f0f0f0", "muted": "#999999", "accent": "#d1d1d1", "selected": "#383838",
    "line": "#292929", "blue": "#3a6ba9",
}
GLYPHS = {
    "Songs": "♫", "Albums": "▣", "Artists": "♙", "Genres": "♩", "Composers": "♬",
    "Folders": "▱", "Favorites": "♥", "On Repeat": "↻", "Forgotten Favorites": "♡",
    "Never Played": "▷", "Recently Added": "◷", "Library Health": "✓", "Settings": "⚙",
}


def font(widget, px, weight=QFont.Weight.Normal):
    styled = widget.font()
    styled.setPixelSize(max(1, round(px)))
    styled.setWeight(weight)
    return styled


def label(text, name=None, wrap=False):
    widget = QLabel(text)
    widget.setTextFormat(Qt.TextFormat.PlainText)
    if name:
        widget.setObjectName(name)
    widget.setWordWrap(wrap)
    return widget


def button(text, action=None, accessible=None, name=None):
    widget = QPushButton(text)
    if action:
        widget.clicked.connect(action)
    if accessible:
        widget.setAccessibleName(accessible)
        widget.setToolTip(accessible)
    if name:
        widget.setObjectName(name)
    return widget


def row(*widgets, spacing=8):
    layout = QHBoxLayout()
    layout.setSpacing(spacing)
    layout.setContentsMargins(0, 0, 0, 0)
    for widget in widgets:
        if widget is None:
            layout.addStretch()
        else:
            layout.addWidget(widget)
    return layout


def column(*widgets, spacing=8):
    layout = QVBoxLayout()
    layout.setSpacing(spacing)
    layout.setContentsMargins(0, 0, 0, 0)
    for widget in widgets:
        if widget is None:
            layout.addStretch()
        else:
            layout.addWidget(widget)
    return layout


def frame(name="", layout=None):
    widget = QFrame()
    widget.setObjectName(name)
    if layout:
        widget.setLayout(layout)
    return widget


def icon(name, color, size=20):
    canvas = QPixmap(size * 2, size * 2)
    canvas.fill(Qt.GlobalColor.transparent)
    canvas.setDevicePixelRatio(2)
    painter = QPainter(canvas)
    painter.setRenderHint(QPainter.RenderHint.Antialiasing)
    painter.scale(size / 24, size / 24)
    painter.setPen(QPen(QColor(color), 1.7, Qt.PenStyle.SolidLine, Qt.PenCapStyle.RoundCap, Qt.PenJoinStyle.RoundJoin))

    def path(*points, fill=False):
        shape = QPainterPath()
        shape.moveTo(*points[0])
        for point in points[1:]:
            shape.lineTo(*point)
        if fill:
            shape.closeSubpath()
            painter.fillPath(shape, QColor(color))
        else:
            painter.drawPath(shape)

    if name in ("play", "next", "previous"):
        if name == "play":
            path((8, 4), (21, 12), (8, 20), fill=True)
        elif name == "next":
            path((5, 6), (15, 12), (5, 18), fill=True)
            painter.drawLine(18, 6, 18, 18)
        else:
            path((19, 6), (9, 12), (19, 18), fill=True)
            painter.drawLine(6, 6, 6, 18)
    elif name == "pause":
        painter.fillRect(7, 5, 4, 14, QColor(color))
        painter.fillRect(14, 5, 4, 14, QColor(color))
    elif name == "queue":
        for y in (6, 12, 18):
            painter.drawPoint(4, y)
            painter.drawLine(8, y, 20, y)
    elif name == "sleep":
        painter.drawEllipse(4, 4, 16, 16)
        path((12, 7), (12, 12), (15, 14))
    elif name == "shuffle":
        path((4, 6), (7, 6), (16, 18), (20, 18))
        path((4, 18), (7, 18), (10, 14))
        path((13, 10), (16, 6), (20, 6))
        path((17, 3), (20, 6), (17, 9))
        path((17, 15), (20, 18), (17, 21))
    elif name == "repeat":
        path((3, 12), (3, 6), (20, 6), (17, 3))
        path((20, 6), (17, 9))
        path((21, 12), (21, 18), (4, 18), (7, 15))
        path((4, 18), (7, 21))
    elif name == "volume":
        path((3, 9), (7, 9), (12, 5), (12, 19), (7, 15), (3, 15), fill=True)
        painter.drawArc(QRectF(10, 7, 10, 10), -60 * 16, 120 * 16)
        painter.drawArc(QRectF(8, 3, 16, 18), -55 * 16, 110 * 16)
    elif name == "sidebar":
        painter.drawRoundedRect(QRectF(3, 4, 18, 16), 2, 2)
        painter.drawLine(9, 4, 9, 20)
    elif name == "more":
        for x in (5, 12, 19):
            painter.drawEllipse(QRectF(x - 1, 11, 2, 2))
    elif name == "plus":
        painter.drawLine(5, 12, 19, 12)
        painter.drawLine(12, 5, 12, 19)
    elif name == "down":
        path((5, 9), (12, 16), (19, 9))
    elif name == "back":
        path((15, 5), (8, 12), (15, 19))
    elif name == "search":
        painter.drawEllipse(QRectF(4, 4, 11, 11))
        painter.drawLine(13, 13, 20, 20)
    painter.end()
    return QIcon(canvas)


class Record(QWidget):
    def __init__(self):
        super().__init__()
        self.setFixedSize(142, 142)
        self.setAccessibleName("Record artwork")

    def paintEvent(self, event):
        pen = QPainter(self)
        pen.setRenderHint(QPainter.RenderHint.Antialiasing)
        pen.setPen(Qt.PenStyle.NoPen)
        pen.setBrush(QColor("#d1d1d1"))
        pen.drawRoundedRect(QRectF(self.rect()), 5, 5)
        pen.setBrush(QColor("#2e2e2e"))
        pen.drawEllipse(QRectF(15, 15, 112, 112))
        pen.setPen(QPen(QColor(255, 255, 255, 17), 0.6))
        pen.setBrush(Qt.BrushStyle.NoBrush)
        for i in range(8):
            size = 142 * (0.39 + i * 0.049)
            pen.drawEllipse(QRectF(71 - size / 2, 71 - size / 2, size, size))
        pen.setPen(Qt.PenStyle.NoPen)
        pen.setBrush(QColor("#a3a3a3"))
        pen.drawEllipse(QRectF(51, 51, 40, 40))
        pen.setBrush(QColor("#2e2e2e"))
        pen.drawEllipse(QRectF(68.5, 68.5, 5, 5))


def draw_art(painter, rect, pixmap, colors, glyph="♪", roundness=5):
    painter.save()
    clip = QPainterPath()
    clip.addRoundedRect(rect, roundness, roundness)
    painter.setClipPath(clip)
    if pixmap and not pixmap.isNull():
        width, height = pixmap.width(), pixmap.height()
        side = min(width, height)
        painter.drawPixmap(rect, pixmap, QRectF((width - side) / 2, (height - side) / 2, side, side))
    else:
        painter.fillRect(rect, QColor(colors["sidebar"]))
        painter.setPen(QColor(colors["muted"]))
        note = painter.font()
        note.setPixelSize(max(10, int(rect.width() * 0.38)))
        painter.setFont(note)
        painter.drawText(rect, Qt.AlignmentFlag.AlignCenter, glyph)
    painter.restore()


class CoverButton(QPushButton):
    def __init__(self, owner, size, action=None):
        super().__init__()
        self.owner = owner
        self.pixmap = None
        self.setFixedSize(size, size)
        self.setAccessibleName("Now playing artwork")
        if action:
            self.clicked.connect(action)

    def paintEvent(self, event):
        painter = QPainter(self)
        painter.setRenderHints(QPainter.RenderHint.Antialiasing | QPainter.RenderHint.SmoothPixmapTransform)
        draw_art(painter, QRectF(self.rect()), self.pixmap, self.owner.colors, roundness=5 if self.width() < 80 else 16)
        if self.hasFocus():
            painter.setPen(QPen(QColor(self.owner.colors["blue"]), 2))
            painter.drawRoundedRect(QRectF(self.rect()).adjusted(1, 1, -1, -1), 5, 5)


class SeekSlider(QSlider):
    def __init__(self, accessible, maximum):
        super().__init__(Qt.Orientation.Horizontal)
        self.setRange(0, maximum)
        self.setAccessibleName(accessible)

    def mousePressEvent(self, event):
        if event.button() == Qt.MouseButton.LeftButton:
            point = int(event.position().x())
            value = QStyle.sliderValueFromPosition(self.minimum(), self.maximum(), point, self.width())
            self.setValue(value)
            self.setSliderPosition(value)
        super().mousePressEvent(event)


class LibraryDelegate(QStyledItemDelegate):
    def __init__(self, owner, parent):
        super().__init__(parent)
        self.owner = owner

    def sizeHint(self, option, index):
        group, *_ = index.data(Qt.ItemDataRole.UserRole)
        base = 66 if group else (60 if self.owner.compact else 50)
        return QSize(100, round(base * max(1, self.owner.scale)))

    def paint(self, painter, option, index):
        owner = self.owner
        is_group, key, title, subtitle, paths = index.data(Qt.ItemDataRole.UserRole)
        colors = owner.colors
        painter.save()
        painter.setRenderHints(QPainter.RenderHint.Antialiasing | QPainter.RenderHint.SmoothPixmapTransform)
        rect = QRectF(option.rect.adjusted(2, 1, -2, -1))
        if option.state & QStyle.StateFlag.State_Selected:
            painter.setBrush(QColor(colors["selected"]))
            painter.setPen(Qt.PenStyle.NoPen)
            painter.drawRoundedRect(rect, 6, 6)
        elif option.state & QStyle.StateFlag.State_MouseOver:
            painter.setBrush(QColor(colors["bar"]))
            painter.setPen(Qt.PenStyle.NoPen)
            painter.drawRoundedRect(rect, 6, 6)
        size = 48 if is_group else 28
        art = QRectF(rect.x() + 8, rect.center().y() - size / 2, size, size)
        glyph = GLYPHS.get(owner.section, "♫") if is_group else "♫"
        image = owner.artwork(paths[0], thumbnail=True) if paths else None
        draw_art(painter, art, image, colors, glyph, 24 if is_group and owner.section == "Artists" else 5)
        left = art.right() + 11
        margin = 33 if is_group else (70 if owner.compact else 260 * owner.scale)
        width = max(10, rect.right() - left - margin)
        top = rect.center().y() - (24 if owner.compact and not is_group else 17)
        painter.setFont(font(owner, 14 * owner.scale, QFont.Weight.Medium))
        painter.setPen(QColor(colors["ink"]))
        self.line(painter, title, left, top, width, 19 * owner.scale)
        painter.setFont(font(owner, 12 * owner.scale))
        painter.setPen(QColor(colors["muted"]))
        self.line(painter, subtitle, left, top + 18 * owner.scale, width, 16 * owner.scale)
        if is_group:
            self.line(painter, "›", rect.right() - 21, rect.center().y() - 9, 20, 18)
        else:
            track = owner.library.tracks[key]
            if owner.library.current == key:
                painter.setPen(QColor(colors["blue"]))
                self.line(painter, "▴", art.right() - 8, art.bottom() - 13, 9, 13)
                painter.setPen(QColor(colors["muted"]))
            duration = time_label(track["duration"])
            painter.setFont(font(owner, 11 * owner.scale))
            if owner.compact:
                self.line(painter, duration, left, top + 34 * owner.scale, width, 15 * owner.scale)
            else:
                bitrate = f"{round(track['bitrate'] / 1000):,} kbps" if track["bitrate"] else "—"
                for text, offset, column_width in ((track["codec"], 249, 62), (bitrate, 178, 88), (duration, 101, 34)):
                    self.line(painter, text, rect.right() - offset * owner.scale, rect.center().y() - 9,
                              column_width * owner.scale, 18)
            painter.setFont(font(owner, 15))
            self.line(painter, "♥" if key in owner.library.favorites else "♡", rect.right() - 58,
                      rect.center().y() - 10, 23, 20)
            self.line(painter, "⋯", rect.right() - 27, rect.center().y() - 10, 23, 20)
        painter.restore()

    @staticmethod
    def line(painter, text, x, y, width, height):
        clipped = painter.fontMetrics().elidedText(text, Qt.TextElideMode.ElideRight, int(width))
        painter.drawText(QRectF(x, y, width, height), Qt.AlignmentFlag.AlignVCenter, clipped)


class LyricsPanel(QWidget):
    def __init__(self, owner):
        super().__init__()
        self.owner = owner
        self.lines, self.timestamps = [], []
        self.active = -1
        self.follow = True
        self.source = label("", "muted")
        self.resume = button("Resume following", self.resume_follow)
        self.resume.hide()
        self.list = QListWidget()
        self.list.setObjectName("lyricList")
        self.list.setAccessibleName("Song lyrics")
        self.list.setWordWrap(True)
        self.list.setVerticalScrollMode(QAbstractItemView.ScrollMode.ScrollPerPixel)
        self.list.setSelectionMode(QAbstractItemView.SelectionMode.NoSelection)
        self.list.setHorizontalScrollBarPolicy(Qt.ScrollBarPolicy.ScrollBarAlwaysOff)
        self.list.itemClicked.connect(self.jump)
        self.list.verticalScrollBar().sliderPressed.connect(self.suspend)
        self.list.viewport().installEventFilter(self)
        self.animation = QVariantAnimation(self, duration=260)
        self.animation.valueChanged.connect(lambda value: self.list.verticalScrollBar().setValue(int(value)))
        layout = column(spacing=8)
        layout.addLayout(row(self.source, None, self.resume))
        self.empty = label("No lyrics found", "muted")
        self.empty.setAlignment(Qt.AlignmentFlag.AlignCenter)
        layout.addWidget(self.empty, 1)
        layout.addWidget(self.list, 1)
        self.setLayout(layout)

    def eventFilter(self, watched, event):
        if event.type() == event.Type.Wheel and self.timestamps:
            self.suspend()
        return super().eventFilter(watched, event)

    def set_text(self, text, source=""):
        self.animation.stop()
        self.lines = parse_lyrics(text)
        self.timestamps = [stamp for stamp, _ in self.lines]
        self.active = -1
        self.follow = True
        self.resume.hide()
        self.source.setText("Unsaved changes" if source else "")
        self.list.clear()
        self.empty.setVisible(not text)
        self.list.setVisible(bool(text))
        if self.lines:
            for _, line in self.lines:
                item = QListWidgetItem(line or "♪", self.list)
                item.setFont(font(self, 24, QFont.Weight.DemiBold))
                item.setForeground(QColor(self.owner.colors["muted"]))
                item.setTextAlignment(Qt.AlignmentFlag.AlignCenter)
        elif text:
            for line in text.splitlines():
                item = QListWidgetItem(line or " ", self.list)
                item.setFont(font(self, 28))
                item.setTextAlignment(Qt.AlignmentFlag.AlignCenter)
        self.update_position(self.owner.player.position)

    def suspend(self):
        if self.timestamps:
            self.animation.stop()
            self.follow = False
            self.resume.show()

    def resume_follow(self):
        self.follow = True
        self.resume.hide()
        self.scroll()

    def jump(self, item):
        if self.timestamps:
            self.owner.player.seek(self.timestamps[self.list.row(item)])
            self.resume_follow()

    def update_position(self, seconds):
        if not self.timestamps:
            return
        line = bisect_right(self.timestamps, seconds) - 1
        if line != self.active:
            if self.active >= 0:
                self.list.item(self.active).setForeground(QColor(self.owner.colors["muted"]))
            self.active = line
            if line >= 0:
                self.list.item(line).setForeground(QColor(self.owner.colors["ink"]))
            if self.follow:
                self.scroll()

    def scroll(self):
        if self.active < 0:
            return
        bar = self.list.verticalScrollBar()
        start = bar.value()
        self.animation.stop()
        self.list.scrollToItem(self.list.item(self.active), QAbstractItemView.ScrollHint.PositionAtCenter)
        end = bar.value()
        if self.owner.library.settings["smooth"] and self.isVisible() and start != end:
            bar.setValue(start)
            self.animation.setStartValue(start)
            self.animation.setEndValue(end)
            self.animation.start()


def stylesheet(colors, scale):
    c = colors
    return f"""
    QWidget {{ color: {c['ink']}; font-size: {round(13 * scale)}px; }}
    QMainWindow, QDialog, QWidget#paper {{ background: {c['paper']}; }}
    QFrame#sidebar, QListWidget#nav {{ background: {c['sidebar']}; }}
    QFrame#sidebarDivider {{ background: {c['line']}; }}
    QFrame#toolbar {{ border-bottom: 1px solid {c['line']}; }}
    QFrame#playerBar {{ background: {c['bar']}; border-radius: 12px; }}
    QFrame#card {{ background: {c['surface']}; border-radius: 16px; }}
    QLabel#muted {{ color: {c['muted']}; }}
    QLabel#heading {{ font-size: {round(22 * scale)}px; font-weight: 600; }}
    QLabel#hero {{ font-size: 30px; }}
    QLabel#small {{ font-size: {round(11 * scale)}px; color: {c['muted']}; }}
    QLabel#mono {{ font-family: monospace; font-size: 11px; color: {c['muted']}; }}
    QLabel#navHeading {{ font-size: {round(10 * scale)}px; color: {c['muted']}; font-weight: 600; padding: 0 9px; }}
    QPushButton {{
        border: 1px solid {c['line']}; background: {c['surface']}; padding: 5px 11px; border-radius: 6px;
    }}
    QPushButton:hover, QPushButton:checked {{ background: {c['selected']}; }}
    QPushButton:focus, QLineEdit:focus {{ border: 1px solid {c['blue']}; }}
    QPushButton:disabled {{ color: {c['muted']}; }}
    QPushButton#flat, QPushButton#transport, QPushButton#trackLink, QPushButton#artistLink {{
        border: 1px solid transparent; background: transparent; padding: 4px;
    }}
    QPushButton#flat:hover, QPushButton#transport:hover, QPushButton#transport:checked {{ background: {c['selected']}; }}
    QPushButton#flat:focus, QPushButton#transport:focus, QPushButton#trackLink:focus {{ border-color: {c['blue']}; }}
    QPushButton#playButton {{
        border: 1px solid transparent; background: {c['blue']}; border-radius: 18px; color: white;
    }}
    QPushButton#playButton:focus {{ border: 2px solid {c['ink']}; }}
    QPushButton#playButton:disabled {{ background: #879aaf; }}
    QLabel#settingTitle {{ font-size: {round(16 * scale)}px; font-weight: 600; }}
    QPushButton#primary {{
        color: {c['paper']}; background: {c['ink']}; padding: 9px 22px; border-radius: 15px;
    }}
    QPushButton#trackLink {{ text-align: left; font-weight: 600; }}
    QPushButton#trackLink:hover, QPushButton#artistLink:hover {{ color: {c['blue']}; }}
    QPushButton#artistLink {{ text-align: left; color: {c['muted']}; }}
    QPushButton::menu-indicator {{ width: 0; }}
    QLineEdit, QComboBox {{
        padding: 7px 9px; border-radius: 7px; border: 1px solid {c['line']}; background: {c['surface']};
    }}
    QListWidget, QScrollArea {{ border: none; background: transparent; outline: 0; }}
    QListWidget#nav::item {{ border-radius: 6px; padding: 5px 9px; }}
    QListWidget#nav::item:selected, QListWidget::item:selected {{ background: {c['selected']}; color: {c['ink']}; }}
    QListWidget#nav::item:hover {{ background: {c['bar']}; }}
    QListWidget#lyricList::item {{ padding: 6px; }}
    QSlider::groove:horizontal {{ height: 4px; background: {c['line']}; border-radius: 2px; }}
    QSlider::sub-page:horizontal {{ background: {c['accent']}; border-radius: 2px; }}
    QSlider::handle:horizontal {{ height: 11px; width: 11px; margin: -4px 0; background: {c['accent']}; border-radius: 5px; }}
    QMenu, QMenuBar {{ background: {c['surface']}; }}
    QMenu::item {{ padding: 5px 22px; }}
    QMenu::item:selected, QMenuBar::item:selected {{ background: {c['selected']}; }}
    QMenu::item:disabled {{ color: {c['muted']}; }}
    """

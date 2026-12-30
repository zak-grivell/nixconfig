"""Hyprland quick settings, launched on demand by Super+comma."""

import os
import subprocess
import threading
import time
from pathlib import Path

import gi

gi.require_version("Gtk", "3.0")
gi.require_version("Gdk", "3.0")
gi.require_version("GtkLayerShell", "0.1")
from gi.repository import Gdk, GLib, Gtk, GtkLayerShell as Layer, Pango

CSS = b"""
window { background: transparent; }
#panel { background: rgba(35,38,52,.98); border: 1px solid #626880;
         border-radius: 24px; padding: 18px; }
#panel * { font-family: "DejaVu Sans"; font-size: 13px; color: #eff1ff; }
#panel #title { font-size: 19px; font-weight: bold; }
#panel #detail { font-size: 12px; color: #c6d0f5; }
#panel #label { font-weight: bold; }
.card { background: #363a4f; border-radius: 16px; padding: 10px; }
button { background: transparent; border: none; box-shadow: none;
         padding: 6px; border-radius: 12px; min-width: 20px; min-height: 20px; }
button:hover, button:focus { background: #51576d; }
#panel image { color: #c6d0f5; padding: 5px; }
#panel .active image { background: #8caaee; color: #232634; border-radius: 18px; }
scale { padding: 8px; }
scale trough, scale highlight { min-height: 9px; border-radius: 8px; }
scale trough { background: #565d76; }
scale highlight { background: #babbf1; }
scale slider { background: white; min-width: 16px; min-height: 16px; }
"""


def run(*args):
    try:
        return subprocess.check_output(args, text=True, stderr=subprocess.DEVNULL,
                                       timeout=3, env=dict(os.environ, LC_ALL="C")).strip()
    except (OSError, subprocess.SubprocessError):
        return None


def box(vertical=False, card=False):
    widget = Gtk.Box(orientation=Gtk.Orientation.VERTICAL if vertical else
                     Gtk.Orientation.HORIZONTAL, spacing=6)
    if card:
        widget.get_style_context().add_class("card")
    return widget


def label(text, name="label"):
    widget = Gtk.Label(label=text, xalign=0, hexpand=True)
    widget.set_name(name)
    widget.set_ellipsize(Pango.EllipsizeMode.END)
    widget.set_max_width_chars(24)
    return widget


def button(icon, hint, callback):
    widget = Gtk.Button(tooltip_text=hint)
    widget.add(Gtk.Image.new_from_icon_name(icon + "-symbolic", Gtk.IconSize.LARGE_TOOLBAR))
    widget.connect("clicked", lambda _: callback())
    return widget


def active(widget, enabled):
    style = widget.get_style_context()
    (style.add_class if enabled else style.remove_class)("active")


SINK = "@DEFAULT_AUDIO_SINK@"
MIC = "@DEFAULT_AUDIO_SOURCE@"


class Centre(Gtk.Application):
    def __init__(self):
        super().__init__(application_id="local.zak.ControlCentre")
        self.pending = {}
        self.revision = 0
        self.updating = False
        self.polling = False

    def launch(self, *args):
        subprocess.Popen(args, start_new_session=True)
        self.quit()

    def change(self, *args):
        def worker():
            if run(*args) is None:
                GLib.idle_add(self.message.set_text, "Couldn’t change this setting")
            GLib.idle_add(self.refresh_once)
        threading.Thread(target=worker, daemon=True).start()

    def slider(self, parent, title, icon, minimum, command, click):
        row = box()
        toggle = button(icon, title, click)
        row.add(toggle)
        row.add(label(title))
        value = label("", "detail")
        value.set_hexpand(False)
        row.add(value)
        parent.add(row)
        scale = Gtk.Scale.new_with_range(Gtk.Orientation.HORIZONTAL, minimum, 100, 1)
        scale.set_draw_value(False)
        parent.add(scale)

        def slide(widget):
            if self.updating:
                return
            level = round(widget.get_value())
            value.set_text(f"{level}%")
            if title in self.pending:
                GLib.source_remove(self.pending[title])
            self.revision += 1
            self.polling = False
            self.pending[title] = GLib.timeout_add(45, apply)

        def apply():
            del self.pending[title]
            subprocess.Popen(command(round(scale.get_value())))
            return False

        scale.connect("value-changed", slide)
        return toggle, value, scale

    def tile(self, parent, title, icon, action):
        tile = button(icon, title, action)
        image = tile.get_child()
        tile.remove(image)
        row = box()
        row.add(image)
        lines = box(True)
        lines.add(label(title))
        detail = label("", "detail")
        lines.add(detail)
        row.add(lines)
        tile.add(row)
        parent.add(tile)
        return tile, detail

    def screenshot(self):
        directory = Path(GLib.get_user_special_dir(GLib.UserDirectory.DIRECTORY_PICTURES)
                         or Path.home() / "Pictures")
        directory.mkdir(exist_ok=True, parents=True)
        target = directory / time.strftime("Screenshot %Y-%m-%d %H-%M-%S.png")
        self.get_active_window().hide()
        GLib.timeout_add(250, self.launch, "grim", str(target))

    def do_activate(self):
        if self.get_windows():
            self.quit()
            return
        window = Gtk.ApplicationWindow(application=self)
        Layer.init_for_window(window)
        Layer.set_namespace(window, "control-centre")
        Layer.set_layer(window, Layer.Layer.OVERLAY)
        Layer.set_keyboard_mode(window, Layer.KeyboardMode.EXCLUSIVE)
        for edge in (Layer.Edge.TOP, Layer.Edge.RIGHT, Layer.Edge.LEFT, Layer.Edge.BOTTOM):
            Layer.set_anchor(window, edge, True)
        window.set_visual(window.get_screen().get_rgba_visual())
        window.connect("key-press-event", self.key)
        css = Gtk.CssProvider()
        css.load_from_data(CSS)
        Gtk.StyleContext.add_provider_for_screen(window.get_screen(), css, 800)
        panel = box(True)
        panel.set_name("panel")
        panel.set_spacing(10)
        panel.set_size_request(405, -1)
        panel.set_halign(Gtk.Align.END)
        panel.set_valign(Gtk.Align.START)
        panel.set_margin_top(16)
        panel.set_margin_end(16)
        window.add(panel)
        window.add_events(Gdk.EventMask.BUTTON_PRESS_MASK)
        def outside_click(widget, event):
            rect = panel.get_allocation()
            if not (rect.x <= event.x < rect.x + rect.width and
                    rect.y <= event.y < rect.y + rect.height):
                self.quit()

        window.connect("button-press-event", outside_click)
        header = box()
        header.add(label("Control Centre", "title"))
        header.add(button("preferences-system-notifications", "Restore last notification",
                          lambda: self.launch("makoctl", "restore")))
        header.add(button("camera-photo", "Save screenshot to Pictures", self.screenshot))
        header.add(button("window-close", "Close", self.quit))
        panel.add(header)

        network = box(True, True)
        wifi = box()
        self.wifi = self.tile(wifi, "Wi-Fi", "network-wireless", self.toggle_wifi)
        wifi.add(button("go-next", "Choose network", lambda: self.launch("ghostty", "-e", "nmtui", "connect")))
        network.add(wifi)
        self.bt = self.tile(network, "Bluetooth", "bluetooth", lambda: self.launch("blueman-manager"))
        panel.add(network)

        switches = box(False, True)
        switches.set_homogeneous(True)
        self.focus = self.tile(switches, "Focus", "notifications-disabled",
                               lambda: self.change("makoctl", "mode", "-t", "do-not-disturb"))
        self.night = self.tile(switches, "Night Light", "weather-clear-night", self.toggle_night)
        panel.add(switches)

        controls = box(True, True)
        self.light = self.slider(controls, "Brightness", "display-brightness", 20,
                                 lambda n: ["hyprctl", "hyprsunset", "gamma", str(n)],
                                 lambda: self.change("hyprctl", "hyprsunset", "gamma", "100"))
        self.light[0].set_tooltip_text("Reset software brightness")
        self.sound = self.slider(controls, "Volume", "audio-volume-high", 0,
                                 lambda n: ["wpctl", "set-volume", SINK, f"{n}%"],
                                 lambda: self.change("wpctl", "set-mute", SINK, "toggle"))
        self.sound[0].set_tooltip_text("Mute or unmute sound")
        row = box()
        self.mic = self.tile(row, "Microphone", "audio-input-microphone",
                             lambda: self.change("wpctl", "set-mute", MIC, "toggle"))
        row.add(button("preferences-system", "Audio devices and app volumes",
                       lambda: self.launch("pavucontrol")))
        controls.add(row)
        panel.add(controls)

        media = box(False, True)
        self.track = label("Now Playing")
        media.add(self.track)
        for icon, action in [("skip-backward", "previous"), ("playback-start", "play-pause"),
                             ("skip-forward", "next")]:
            control = button("media-" + icon, action, lambda a=action: self.change("playerctl", a))
            media.add(control)
            if action == "play-pause":
                self.play = control
        panel.add(media)
        self.message = label("", "detail")
        panel.add(self.message)
        window.show_all()
        self.refresh_once()
        GLib.timeout_add_seconds(2, self.poll)

    def key(self, window, event):
        if event.keyval == Gdk.KEY_Escape or (event.keyval == Gdk.KEY_comma and
                                              event.state & Gdk.ModifierType.SUPER_MASK):
            self.quit()
            return True
        return False

    def toggle_wifi(self):
        if hasattr(self, "wireless"):
            self.change("nmcli", "radio", "wifi", "off" if self.wireless else "on")

    def toggle_night(self):
        if hasattr(self, "warm"):
            self.change("hyprctl", "hyprsunset", "temperature", "6500" if self.warm else "4000")

    def poll(self):
        if not self.polling:
            self.refresh_once()
        return True

    def refresh_once(self):
        self.polling = True
        self.revision += 1
        threading.Thread(target=self.read, args=(self.revision,), daemon=True).start()
        return False

    def read(self, revision):
        data = [run(*cmd.split()) or "" for cmd in [
            "nmcli radio wifi", "nmcli -t -e no -f TYPE,STATE,CONNECTION device",
            "bluetoothctl devices Connected", "makoctl mode", "hyprctl hyprsunset temperature",
            "hyprctl hyprsunset gamma", f"wpctl get-volume {SINK}", f"wpctl get-volume {MIC}",
            "playerctl status", "playerctl metadata xesam:title"]]
        GLib.idle_add(self.update, revision, *data)

    def update(self, revision, radio, devices, bt, modes, temp, gamma, sound, mic, status, title):
        if revision != self.revision:
            return
        self.polling = False
        self.wireless = radio == "enabled"
        network = next((s.split(":", 2)[2] for s in devices.splitlines()
                        if s.startswith("wifi:connected:")), "")
        self.wifi[1].set_text(network or ("On" if self.wireless else "Off"))
        active(self.wifi[0], self.wireless)
        count = len(bt.splitlines())
        self.bt[1].set_text(f"{count} connected" if count else "Manage devices")
        active(self.bt[0], count > 0)
        quiet = "do-not-disturb" in modes.split()
        active(self.focus[0], quiet)
        self.focus[1].set_text("Do not disturb" if quiet else "Off")
        self.warm = temp.isdigit() and int(temp) < 5500
        active(self.night[0], self.warm)
        self.night[1].set_text("On" if self.warm else "Off")
        active(self.mic[0], bool(mic) and "MUTED" not in mic)
        self.mic[1].set_text(("Muted" if "MUTED" in mic else "On") if mic else "Unavailable")
        self.updating = True
        for name, widgets, level in [("Brightness", self.light, gamma),
                                    ("Volume", self.sound, sound)]:
            toggle, value, scale = widgets
            if name in self.pending:
                continue
            try:
                n = round(float(level.split()[1]) * 100 if name == "Volume" else float(level))
            except (ValueError, IndexError):
                value.set_text("Unavailable")
                scale.set_sensitive(False)
                continue
            scale.set_sensitive(True)
            scale.set_value(n)
            value.set_text("Muted" if "MUTED" in level else f"{n}%")
        self.updating = False
        self.track.set_text(title or status or "Nothing playing")
        self.track.set_tooltip_text(title)
        icon = "pause" if status == "Playing" else "start"
        self.play.get_child().set_from_icon_name(f"media-playback-{icon}-symbolic",
                                                 Gtk.IconSize.LARGE_TOOLBAR)
        self.message.set_text("Ethernet connected" if "ethernet:connected:" in devices else "")


Centre().run()

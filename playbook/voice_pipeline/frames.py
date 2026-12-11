"""One small JPEG of the running game's window per spoken line, so the coordinator sees what he was looking at.

Only the game window is ever captured, never the desktop or another window: PrintWindow asks that one window to draw
itself into our bitmap, so whatever overlaps it on screen is not in the picture. When the window cannot draw itself
(a black frame, as some Vulkan swapchains give), the screen copy of its client area is used only while the game is the
foreground window, where nothing can cover it; otherwise the frame is skipped.
"""
import ctypes
import ctypes.wintypes as W
import os
import shutil
import time
from pathlib import Path

import numpy as np

import common as C

FRAMES = C.DATA_ROOT / "data" / "frames"
FRAMES_ARCHIVE = C.DATA_ROOT / "data" / "frames_archive"
FRAMES.mkdir(parents=True, exist_ok=True)
FRAMES_ARCHIVE.mkdir(parents=True, exist_ok=True)
WIDTH = 640                 # small enough to cost nothing to read, big enough to see the scene
JPEG_QUALITY = 70
KEEP_S = 24 * 3600          # older frames move to the archive (never deleted)
MIN_GAP_S = 1.0             # back-to-back lines a second apart share a frame's worth of information

u32 = ctypes.WinDLL("user32", use_last_error=True)
g32 = ctypes.WinDLL("gdi32", use_last_error=True)
# Handles are 64-bit: without declared types ctypes passes them as 32-bit ints and the calls overflow or misfire.
u32.GetDC.restype = W.HDC
u32.GetDC.argtypes = [W.HWND]
u32.ReleaseDC.argtypes = [W.HWND, W.HDC]
u32.PrintWindow.argtypes = [W.HWND, W.HDC, W.UINT]
u32.GetForegroundWindow.restype = W.HWND
u32.GetClientRect.argtypes = [W.HWND, ctypes.POINTER(W.RECT)]
g32.CreateCompatibleDC.restype = W.HDC
g32.CreateCompatibleDC.argtypes = [W.HDC]
g32.CreateCompatibleBitmap.restype = W.HBITMAP
g32.CreateCompatibleBitmap.argtypes = [W.HDC, ctypes.c_int, ctypes.c_int]
g32.SelectObject.restype = W.HGDIOBJ
g32.SelectObject.argtypes = [W.HDC, W.HGDIOBJ]
g32.DeleteObject.argtypes = [W.HGDIOBJ]
g32.DeleteDC.argtypes = [W.HDC]
g32.BitBlt.argtypes = [W.HDC, ctypes.c_int, ctypes.c_int, ctypes.c_int, ctypes.c_int, W.HDC, ctypes.c_int,
                       ctypes.c_int, W.DWORD]
g32.GetDIBits.argtypes = [W.HDC, W.HBITMAP, W.UINT, W.UINT, ctypes.c_void_p, ctypes.c_void_p, W.UINT]
PW_CLIENTONLY, PW_RENDERFULLCONTENT = 1, 2
EDITOR_MARK = "Godot Engine"   # the editor's title; the running game's window title lacks it

_last_t = 0.0
_last_prune = 0.0


class BITMAPINFOHEADER(ctypes.Structure):
    _fields_ = [("biSize", W.DWORD), ("biWidth", W.LONG), ("biHeight", W.LONG), ("biPlanes", W.WORD),
                ("biBitCount", W.WORD), ("biCompression", W.DWORD), ("biSizeImage", W.DWORD),
                ("biXPelsPerMeter", W.LONG), ("biYPelsPerMeter", W.LONG), ("biClrUsed", W.DWORD),
                ("biClrImportant", W.DWORD)]


def _godot_pids() -> set:
    import subprocess
    out = subprocess.run(["tasklist", "/FI", "IMAGENAME eq Godot*", "/FO", "CSV", "/NH"], capture_output=True,
                         text=True, creationflags=0x08000000).stdout
    pids = set()
    for line in out.splitlines():
        parts = [p.strip('"') for p in line.split('","')]
        if len(parts) > 1 and parts[1].isdigit():
            pids.add(int(parts[1]))
    return pids


def game_window():
    """The visible top-level window of a Godot process that is not the editor, or None."""
    pids = _godot_pids()
    if not pids:
        return None
    found = []
    PROC = ctypes.WINFUNCTYPE(W.BOOL, W.HWND, W.LPARAM)

    def cb(hwnd, _):
        if not u32.IsWindowVisible(hwnd) or u32.IsIconic(hwnd):
            return True
        pid = W.DWORD()
        u32.GetWindowThreadProcessId(hwnd, ctypes.byref(pid))
        if pid.value not in pids:
            return True
        n = u32.GetWindowTextLengthW(hwnd)
        buf = ctypes.create_unicode_buffer(n + 1)
        u32.GetWindowTextW(hwnd, buf, n + 1)
        if buf.value and EDITOR_MARK not in buf.value:
            found.append(hwnd)
        return True

    u32.EnumWindows(PROC(cb), 0)
    return found[0] if found else None


def _grab(hwnd, from_screen: bool):
    rc = W.RECT()
    u32.GetClientRect(hwnd, ctypes.byref(rc))
    w, h = rc.right, rc.bottom
    if w < 64 or h < 64:
        return None
    wdc = u32.GetDC(hwnd)
    mdc = g32.CreateCompatibleDC(wdc)
    bmp = g32.CreateCompatibleBitmap(wdc, w, h)
    old = g32.SelectObject(mdc, bmp)
    try:
        if from_screen:
            ok = g32.BitBlt(mdc, 0, 0, w, h, wdc, 0, 0, 0x00CC0020)   # SRCCOPY of this window's client DC
        else:
            ok = u32.PrintWindow(hwnd, mdc, PW_CLIENTONLY | PW_RENDERFULLCONTENT)
        if not ok:
            return None
        bi = BITMAPINFOHEADER(ctypes.sizeof(BITMAPINFOHEADER), w, -h, 1, 32, 0, 0, 0, 0, 0, 0)
        arr = np.empty((h, w, 4), dtype=np.uint8)
        g32.GetDIBits(mdc, bmp, 0, h, arr.ctypes.data, ctypes.byref(bi), 0)
        return arr[:, :, 2::-1]   # BGRA -> RGB
    finally:
        g32.SelectObject(mdc, old)
        g32.DeleteObject(bmp)
        g32.DeleteDC(mdc)
        u32.ReleaseDC(hwnd, wdc)


def capture(t: float):
    """Saves the game window as frames/<t>.jpg and returns its path, or None when there is no game window to grab."""
    global _last_t
    if t - _last_t < MIN_GAP_S:
        return None
    _last_t = t
    prune()
    try:
        hwnd = game_window()
        if hwnd is None:
            return None
        img = _grab(hwnd, from_screen=False)
        if img is None or img.max() < 8:   # the window could not draw itself into our bitmap
            if u32.GetForegroundWindow() != hwnd:
                return None   # a screen copy could include whatever covers the game: skip instead
            img = _grab(hwnd, from_screen=True)
            if img is None or img.max() < 8:
                return None
        from PIL import Image
        im = Image.fromarray(np.ascontiguousarray(img))
        im = im.resize((WIDTH, max(1, round(im.height * WIDTH / im.width))), Image.BILINEAR)
        p = FRAMES / f"{t:.2f}.jpg"
        im.save(p, quality=JPEG_QUALITY)
        return p
    except Exception as e:
        C.log(f"frames: capture failed {e!r}")
        return None


def prune():
    """Moves frames older than a day into frames_archive, at most once an hour; nothing is deleted."""
    global _last_prune
    now = time.time()
    if now - _last_prune < 3600:
        return
    _last_prune = now
    for p in FRAMES.glob("*.jpg"):
        try:
            if now - p.stat().st_mtime > KEEP_S:
                shutil.move(str(p), str(FRAMES_ARCHIVE / p.name))
        except OSError:
            pass


if __name__ == "__main__":
    print(game_window(), capture(time.time()))

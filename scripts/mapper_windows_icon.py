"""Set and verify the Windows executable icon using OS resource APIs.

Change the clean export template, never the final Godot EXE/PCK overlay.
Only the supplied ICO bitmap data is used; this reads resource data, not code.
"""
import ctypes as c
from ctypes import wintypes as w
from pathlib import Path
import struct

k = c.WinDLL("kernel32", use_last_error=True)
NAME_CALLBACK = c.WINFUNCTYPE(w.BOOL, w.HMODULE, c.c_void_p, c.c_void_p, c.c_ssize_t)
LANG_CALLBACK = c.WINFUNCTYPE(w.BOOL, w.HMODULE, c.c_void_p, c.c_void_p, w.WORD, c.c_ssize_t)

def api(name, restype, *args):
    f = getattr(k, name)
    f.restype, f.argtypes = restype, args
    return f

load = api("LoadLibraryExW", w.HMODULE, w.LPCWSTR, w.HANDLE, w.DWORD)
free = api("FreeLibrary", w.BOOL, w.HMODULE)
enum_names = api("EnumResourceNamesW", w.BOOL, w.HMODULE, c.c_void_p, NAME_CALLBACK, c.c_ssize_t)
enum_lang = api("EnumResourceLanguagesW", w.BOOL, w.HMODULE, c.c_void_p, c.c_void_p, LANG_CALLBACK, c.c_ssize_t)
find = api("FindResourceExW", w.HANDLE, w.HMODULE, c.c_void_p, c.c_void_p, w.WORD)
resource_size = api("SizeofResource", w.DWORD, w.HMODULE, w.HANDLE)
load_resource = api("LoadResource", w.HANDLE, w.HMODULE, w.HANDLE)
lock_resource = api("LockResource", c.c_void_p, w.HANDLE)
begin = api("BeginUpdateResourceW", w.HANDLE, w.LPCWSTR, w.BOOL)
update = api("UpdateResourceW", w.BOOL, w.HANDLE, c.c_void_p, c.c_void_p, w.WORD, c.c_void_p, w.DWORD)
end = api("EndUpdateResourceW", w.BOOL, w.HANDLE, w.BOOL)
RT_ICON, RT_GROUP_ICON = 3, 14

def pointer(value):
    return value if isinstance(value, int) else c.cast(c.c_wchar_p(value), c.c_void_p)

def check(value):
    if not value:
        raise c.WinError(c.get_last_error())
    return value

def icon_images(path):
    data = Path(path).read_bytes()
    reserved, kind, count = struct.unpack_from("<HHH", data)
    if reserved or kind != 1 or not 1 <= count <= 64:
        raise ValueError(f"{path}: invalid ICO")
    entries = []
    for i in range(count):
        fields = struct.unpack_from("<BBBBHHII", data, 6 + i * 16)
        n, offset = fields[-2:]
        if not n or offset < 6 + 16 * count or offset + n > len(data):
            raise ValueError(f"{path}: invalid icon entry")
        entries.append((fields[:6], data[offset:offset + n]))
    return entries

def walk(module, type_):
    names = []
    @NAME_CALLBACK
    def add_name(_module, _type, raw, _):
        names.append(raw if raw <= 0xFFFF else c.wstring_at(raw))
        return True
    check(enum_names(module, type_, add_name, 0))
    out = []
    for name in names:
        @LANG_CALLBACK
        def add_lang(_module, _type, _name, language, _):
            out.append((name, language))
            return True
        check(enum_lang(module, type_, pointer(name), add_lang, 0))
    return out

def read(module, type_, name, language):
    ref = check(find(module, type_, pointer(name), language))
    size = check(resource_size(module, ref))
    data = check(lock_resource(check(load_resource(module, ref))))
    return c.string_at(data, size)

def replace(exe, icon):
    source = icon_images(icon)
    groups = []
    used = set()
    module = check(load(str(Path(exe).resolve()), None, 2 | 32))
    try:
        groups = walk(module, RT_GROUP_ICON)
        used = {name for name, _ in walk(module, RT_ICON)}
    finally:
        check(free(module))
    ids = [i for i in range(61000, 65535) if i not in used][:len(source)]
    if not groups or len(ids) != len(source): raise ValueError("Missing or unusable PE icon groups")
    h = check(begin(str(Path(exe).resolve()), False))
    result = False
    try:
        def add(type_, name, lang, data):
            b = c.create_string_buffer(data)
            check(update(h, type_, pointer(name), lang, b, len(data)))
        for language in {lang for _, lang in groups}:
            for image_id, (_shape, file) in zip(ids, source, strict=True):
                add(RT_ICON, image_id, language, file)
        group = struct.pack("<HHH", 0, 1, len(ids)) + b"".join(
            struct.pack("<BBBBHHIH", *shape, len(file), image_id)
            for image_id, (shape, file) in zip(ids, source, strict=True))
        for name, language in groups:
            add(RT_GROUP_ICON, name, language, group)
        result = True
    finally:
        check(end(h, not result))

def verify(exe, icon):
    expected = icon_images(icon)
    module = check(load(str(Path(exe).resolve()), None, 2 | 32))
    try:
        groups = walk(module, RT_GROUP_ICON)
        for group, language in groups:
            data = read(module, RT_GROUP_ICON, group, language)
            assert struct.unpack_from("<HHH", data) == (0, 1, len(expected))
            for index, (shape, file) in enumerate(expected):
                fields = struct.unpack_from("<BBBBHHIH", data, 6 + 14 * index)
                assert fields[:-2] == shape and fields[-2] == len(file)
                assert read(module, RT_ICON, fields[-1], language) == file
    finally:
        check(free(module))
    print("Verified Windows PE icon:", len(groups), "resource group(s),", len(expected), "image(s)")

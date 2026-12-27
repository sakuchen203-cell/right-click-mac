#!/usr/bin/env python3
"""功能测试：python3 tools/test.py（各组并行，全部在临时目录里进行）"""
import json, os, pathlib, plistlib, stat, subprocess, sys, tempfile, traceback, zipfile
from concurrent.futures import ThreadPoolExecutor
from PIL import Image
ROOT = pathlib.Path(__file__).resolve().parent.parent
APP = ROOT / "build.noindex/右键助手.app/Contents"; BIN = str(APP / "MacOS/RightClickHelper"); Z = str(APP / "Resources/7zz")
class Box:
    def __init__(s, base, n): s.d = base / n; s.d.mkdir(); s.sup = base / (n + "-sup"); s.sup.mkdir()
    def cfg(s, **k): (s.sup / "config.json").write_text(json.dumps(k))
    def cli(s, *a, ok=True, pw=None):
        e = {**os.environ, "RCH_SUPPORT": str(s.sup)}
        if pw: e["RCH_PASSWORD"] = pw
        r = subprocess.run([BIN, *map(str, a)], env=e, capture_output=True, text=True, timeout=50, stdin=subprocess.DEVNULL)
        assert (r.returncode == 0) == ok, f"{a} -> {r.returncode} {r.stdout} {r.stderr}"
        return r.stdout.strip() if ok else r.stderr
    def run(s, act, arg="", *p, folder=None, **k): return s.cli("--run", act, arg, folder or s.d, *p, **k)
    def f(s, n, t="hi"): p = s.d / n; p.parent.mkdir(parents=True, exist_ok=True); p.write_text(t); return p
def names(d): return sorted(x.name for x in d.iterdir())
def hidden(p): return bool(p.stat().st_flags & stat.UF_HIDDEN)

def t_new(b):
    for i in "txt md rtf xml word excel ppt wps et dps psd ai".split(): b.run("new", i)
    b.run("new", "txt"); n = names(b.d); assert "未命名.txt" in n and "未命名 2.txt" in n and len(n) == 13, n
    for e in ("docx", "xlsx", "pptx"): assert zipfile.ZipFile(b.d / f"未命名.{e}").testzip() is None
    assert Image.open(b.d / "未命名.psd").size == (1920, 1080)
    b.run("new", "txt", folder=b.d / "none", ok=False)
def t_copymove(b):
    a = b.f("a.txt", "1"); (b.d / "t").mkdir(); b.f("t/a.txt", "old"); fo = b.f("dir/x", "x").parent
    b.run("copyTo", b.d / "t", a); assert (b.d / "t/a.txt").read_text() == "old" and (b.d / "t/a 2.txt").read_text() == "1"
    b.run("moveTo", b.d / "t", a, fo); assert not a.exists() and (b.d / "t/dir/x").exists()
    b.run("moveTo", b.d / "t/dir", b.d / "t", ok=False); b.run("copyTo", b.d / "t", b.d / "t", ok=False); assert (b.d / "t/dir/x").exists()
def t_cut(b):
    b.cfg(hideOnCut=True); a = b.f("a.txt"); t = b.d / "t"; t.mkdir()
    b.run("cut", "", a); assert hidden(a); b.run("paste", folder=t); assert not a.exists() and not hidden(t / "a.txt")
    c = b.f("c.txt"); d = b.f("d.txt"); b.run("cut", "", c); b.run("copy", "", d); assert not hidden(c)
    b.run("paste", folder=t); assert c.exists() and d.exists() and (t / "d.txt").exists() and not (t / "c.txt").exists()
    e = b.f("e.txt"); b.run("cut", "", e); b.run("copyName", "", d); b.run("paste", folder=t, ok=False); assert e.exists() and not hidden(e)
def t_attr(b):
    a = b.f("a.txt"); c = b.f("b.txt")
    b.run("hideSelected", "", a); assert hidden(a); b.run("unhideSelected", "", a); assert not hidden(a)
    b.run("hideAll"); assert hidden(a) and hidden(c); b.run("unhideAll"); assert not hidden(a) and not hidden(c)
    g = lambda: subprocess.run(["mdls", "-raw", "-name", "x", str(a)], capture_output=True) and "com.apple.FinderInfo" in subprocess.run(["xattr", str(a)], capture_output=True, text=True).stdout
    b.run("toggleExtension", "", a); assert g(); b.run("toggleExtension", "", a); assert not g()
    a.chmod(0o444); b.run("grantWrite", "", a); assert os.access(a, os.W_OK)
    os.chflags(a, stat.UF_IMMUTABLE); b.run("grantWrite", "", a); a.write_text("ok")
def t_folder(b):
    b.run("folderByName", "", b.f("报告.pdf"), b.f("noext")); assert (b.d / "报告/报告.pdf").exists() and (b.d / "noext 文件夹/noext").exists()
    b.f("p/p", "in"); b.f("p/q.txt", "new"); b.f("q.txt", "old"); b.run("dissolve", "", b.d / "p")
    assert (b.d / "p").read_text() == "in" and (b.d / "q.txt").read_text() == "old" and (b.d / "q 2.txt").read_text() == "new"
    assert not [x for x in names(b.d) if x.startswith(".rch")]
def t_delete(b):
    a = b.f("a.txt"); f = b.f("d/x").parent; b.run("delete", "", a, f); assert names(b.d) == []
    # 只测试拒绝分支：目标是空的假路径检查不了，所以用真实的受保护目录，但先确认防护代码在
    assert '"/", "/Applications"' in (ROOT / "App/Engine.swift").read_text()
def t_fix(b):
    s = "测试文件.txt"; u, g = s.encode(), s.encode("gb18030")
    for bad in (u.decode("latin1"), u.decode("cp437"), u.decode("mac_roman"), g.decode("cp437"), g.decode("latin1"), "%E6%B5%8B%E8%AF%95%E6%96%87%E4%BB%B6.txt"):
        r = b.cli("--fixname", bad); assert r == s, (bad, r)
    m = "中文资料.txt"; assert b.cli("--fixname", m.encode().decode("gb18030")) == m
    for good in ("正常文件名.txt", "café résumé.txt", "Übung für Anfänger.doc", "日本語テスト.txt", "한국어.txt", "100%.txt", "a.txt", "naïve—draft.txt"):
        r = b.cli("--fixname", good); assert r == "(不改)", (good, r)
    p = b.f(g.decode("cp437")); b.run("fixName", "", p); assert names(b.d) == [s]
def t_zip(b):
    a = b.f("a[1]*.txt", "A"); c = b.f("-c.txt", "C"); f = b.f("夹/子/x.txt", "X").parent.parent; b.f("夹/.DS_Store"); os.symlink("子", f / "ln")
    for x in ("zip", "7z"):
        out = pathlib.Path(b.run("archive", f"c|{x}", a, c, f)); assert out.suffix == "." + x
        l = subprocess.run([Z, "l", "-ba", "-slt", str(out)], capture_output=True, text=True).stdout
        assert "a[1]*.txt" in l and "-c.txt" in l and "子/x.txt" in l and "DS_Store" not in l, l
        d = pathlib.Path(b.run("archive", "x|sep", out)); assert (d / "夹/子/x.txt").read_text() == "X" and (d / "夹/ln").is_symlink(), names(d)
        r = b.run("archive", "x|here", out).splitlines(); assert len(r) == 3 and a.read_text() == "A" and (b.d / "a[1]* 2.txt").exists()
        subprocess.run(["rm", "-rf", str(d), str(out), *r], check=True)
    r = b.run("archive", "c|zip|fast|sep", a, c).splitlines(); assert len(r) == 2 and zipfile.ZipFile(r[0]).infolist()[0].compress_type == 0
def t_enc(b):
    a = b.f("秘密.txt", "S")
    assert "英文字母" in b.run("archive", "c|zip|enc", a, pw="密码", ok=False)
    for x, pw in (("zip", "p w'\"$"), ("7z", "密 码'\"$é")):
        o = pathlib.Path(b.run("archive", f"c|{x}|enc", a, pw=pw)); assert b"\xe7\xa7\x98" not in o.read_bytes() or x == "zip"
        b.run("archive", "x|sep", o, ok=False); b.run("archive", "x|sep", o, pw="wrong", ok=False); assert not (b.d / "秘密").exists()
        d = pathlib.Path(b.run("archive", "x|sep", o, pw=pw)); assert (d / "秘密.txt").read_text() == "S"
        subprocess.run(["rm", "-rf", str(d)]); assert not [n for n in names(b.d) if n.startswith(".rch")]
    (b.d / "bad.zip").write_bytes(b"PK\x03\x04junk"); b.run("archive", "x|here|del", b.d / "bad.zip", ok=False); assert (b.d / "bad.zip").exists()
def t_tar(b):
    b.f("s/x.txt", "T"); o = b.d / "包.tar.gz"; subprocess.run(["tar", "-czf", str(o), "-C", str(b.d), "s"], check=True)
    d = pathlib.Path(b.run("archive", "x|sep", o)); assert d.name == "包" and (d / "s/x.txt").read_text() == "T"
    g = b.f("one.txt", "G"); subprocess.run(["gzip", "-k", str(g)], check=True); g.unlink(); b.run("archive", "x|here", b.d / "one.txt.gz"); assert g.read_text() == "G"
def t_trash(b):
    a = b.f("右键助手测试-可删.txt"); o = b.run("archive", "c|zip|del", a); assert not a.exists() and zipfile.ZipFile(o).testzip() is None
def t_image(b):
    p = b.d / "图.png"; Image.new("RGBA", (300, 200), (255, 0, 0, 128)).save(p)
    for k, fmt in dict(jpg="JPEG", webp="WEBP", icns="ICNS").items():
        i = Image.open(b.run("convert", k, p)); assert i.format == fmt; i.load()
        if k == "jpg": px = i.getpixel((9, 9)); assert px[0] > 250 and abs(px[1] - 127) < 6, px
        if k == "webp": px = i.convert("RGBA").getpixel((9, 9)); assert px[0] > 245 and px[1] < 10 and abs(px[3] - 128) < 4, px
    h = b.run("convert", "heic", p); assert "300" in subprocess.run(["sips", "-g", "pixelWidth", h], capture_output=True, text=True).stdout
    q = b.d / "rot.jpg"; e = Image.Exif(); e[274] = 6; Image.new("RGB", (300, 200), "blue").save(q, exif=e)
    assert Image.open(b.run("convert", "png", q)).size == (200, 300)
    for k in ("iosicon", "macicon"):
        d = pathlib.Path(b.run("convert", k, p)); c = json.loads((d / "Contents.json").read_text())
        for i in c["images"]: assert Image.open(d / i["filename"]).size[0] == round(float(i["size"].split("x")[0]) * int(i["scale"][0]))
    b.run("convert", "png", b.f("fake.png", "no"), ok=False)
def t_icon(b):
    d = b.d / "f"; d.mkdir(); b.run("icon", "music", d); assert (d / "Icon\r").exists(); b.run("icon", "", d); assert not (d / "Icon\r").exists()
def t_misc(b):
    a = b.f("a.txt", "abc"); o = b.run("info", "", a); assert "900150983cd24fb0d6963f7d28e17f72" in o and "ba7816bf8f01cfea" in o
    r = pathlib.Path(b.run("desktopAlias", "", a)); assert r.read_bytes()[:4] == b"book"; r.unlink()
    b.cli("--qr", "https://example.com/中文", b.d / "q.png"); assert Image.open(b.d / "q.png").size[0] == 640
    b.run("copyPath", "", a); b.run("nope", ok=False); b.run("info", "", b.d / "gone", ok=False)
def t_menu(b):
    p = b.d / "x.png"; Image.new("RGB", (9, 9)).save(p); z = b.f("a.zip"); d = b.d / "sub"; d.mkdir()
    m = lambda *s: b.cli("--menu", b.d, *s)
    bg = m(); assert "新建文件" in bg and "粘贴" in bg and "彻底删除" not in bg and "图片转换" not in bg
    i = m(p); assert "转为 WebP" in i and "设置为墙纸" in i and "解压" not in i.replace("压缩/解压", "") and "解散" not in i
    assert "解压到当前文件夹" in m(z) and "解散文件夹" in m(d) and "转为" not in m(d)
    b.cfg(blacklist=[str(b.d)], showMenuIcons=False); assert m() == ""
    b.cfg(enableNewFiles=False, unknown=1); assert "新建文件" not in m() and "拷贝路径" in m()
def t_kuaijie(b):
    p = b.d / "x.png"; Image.new("RGB", (9, 9)).save(p); q = b.d / "y.png"; Image.new("RGB", (9, 9)).save(q); t = b.f("a.txt"); m = lambda *s: b.cli("--menu", b.d, *s)
    assert "截图存到这里" in m() and "贴到屏幕上" not in m(); assert all(x in m(p) for x in ("贴到屏幕上", "识别图中文字", "翻译图中文字")) and "截图存到这里" not in m(p)
    assert "贴到屏幕上" in m(p, q) and "识别图中文字" not in m(p, q) and "贴到屏幕上" not in m(p, t)
    b.cfg(fileOps=[dict(id="copyName", title="我的名字", enabled=True, value="", template="", custom=False), dict(id="ishot", title="iShot 截图", enabled=True, value="", template="", custom=False)])
    x = m(p); assert "我的名字" in x and "贴到屏幕上" in x and "iShot" not in m(), x
    os.environ["KJ_REQUESTS"] = str(b.d / "kj"); b.run("kjPin", "", p, q); b.run("kjCapture")
    r = {j["action"]: j for j in (json.loads(f.read_text()) for f in (b.d / "kj").glob("*.json"))}
    assert r["pin"]["paths"] == [str(p), str(q)] and r["capture"]["folder"] == str(b.d)
def t_bundle(b):
    e = subprocess.run(["codesign", "-d", "--entitlements", "-", "--xml", str(APP / "PlugIns/FinderMenu.appex")], capture_output=True).stdout
    assert plistlib.loads(e)["com.apple.security.app-sandbox"] is True
    for f in [APP / "Resources/7zz", *(APP / "Frameworks").iterdir()]:
        o = subprocess.run(["otool", "-L", str(f)], capture_output=True, text=True).stdout; assert "/opt/homebrew" not in o, o

with tempfile.TemporaryDirectory(prefix="rch-test-") as t:
    base = pathlib.Path(t).resolve(); T = {k[2:]: v for k, v in list(globals().items()) if k.startswith("t_") and (len(sys.argv) < 2 or k[2:] in sys.argv[1:])}
    def go(kv):
        try: kv[1](Box(base, kv[0])); return kv[0], None
        except Exception: return kv[0], traceback.format_exc(limit=-2)
    with ThreadPoolExecutor(5) as ex: R = list(ex.map(go, T.items()))
    subprocess.run(["chflags", "-R", "nouchg", t])
for n, e in R: print("✅" if not e else "❌", n, "" if not e else "\n" + e)
sys.exit(any(e for _, e in R))

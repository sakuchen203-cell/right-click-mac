#!/usr/bin/env python3
"""生成空白模板（全部自制）。Office/WPS 格式借助本机 LibreOffice 转换，各格式并行。"""
import pathlib, struct, subprocess, sys, tempfile
from concurrent.futures import ThreadPoolExecutor
out = pathlib.Path(sys.argv[1]).resolve(); out.mkdir(parents=True, exist_ok=True)
SO = "/Applications/LibreOffice.app/Contents/MacOS/soffice"
NS = ('xmlns:office="urn:oasis:names:tc:opendocument:xmlns:office:1.0" xmlns:text="urn:oasis:names:tc:opendocument:xmlns:text:1.0" '
      'xmlns:table="urn:oasis:names:tc:opendocument:xmlns:table:1.0" xmlns:draw="urn:oasis:names:tc:opendocument:xmlns:drawing:1.0" '
      'xmlns:style="urn:oasis:names:tc:opendocument:xmlns:style:1.0" xmlns:fo="urn:oasis:names:tc:opendocument:xmlns:xsl-fo-compatible:1.0"')
def flat(kind, body, styles=""):
    return (f'<?xml version="1.0" encoding="UTF-8"?><office:document {NS} office:version="1.3" '
            f'office:mimetype="application/vnd.oasis.opendocument.{kind}">{styles}<office:body>{body}</office:body></office:document>')
SLIDE = ('<office:automatic-styles><style:page-layout style:name="P"><style:page-layout-properties fo:page-width="33.867cm" fo:page-height="19.05cm" '
         'style:print-orientation="landscape"/></style:page-layout></office:automatic-styles><office:master-styles>'
         '<style:master-page style:name="M" style:page-layout-name="P"/></office:master-styles>')
SRC = {"fodt": flat("text", "<office:text><text:p/></office:text>"),
       "fods": flat("spreadsheet", '<office:spreadsheet><table:table table:name="Sheet1"><table:table-row><table:table-cell/></table:table-row></table:table></office:spreadsheet>'),
       "fodp": flat("presentation", '<office:presentation><draw:page draw:name="1" draw:master-page-name="M"/></office:presentation>', SLIDE)}
JOBS = [("fodt", "docx", "word.docx"), ("fods", "xlsx", "excel.xlsx"), ("fodp", "pptx", "ppt.pptx"),
        ("fodt", "doc", "wps.wps"), ("fods", "xls", "et.et"), ("fodp", "ppt", "dps.dps")]
def job(j):
    src, fmt, name = j
    with tempfile.TemporaryDirectory() as t:
        t = pathlib.Path(t); s = t / f"blank.{src}"; s.write_text(SRC[src], "utf-8")
        subprocess.run([SO, f"-env:UserInstallation=file://{t}/profile", "--headless", "--convert-to", fmt, "--outdir", str(t / "o"), str(s)],
                       check=True, timeout=100, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        (out / name).write_bytes((t / "o" / f"blank.{fmt}").read_bytes())
(out / "rtf.rtf").write_text(r"{\rtf1\ansi\ansicpg936\deff0{\fonttbl{\f0 PingFang SC;}}\f0\fs28 }")
(out / "xml.xml").write_text('<?xml version="1.0" encoding="UTF-8"?>\n<root>\n</root>\n')
W, H = 1920, 1080
def packed(n):
    r = b""
    while n > 0:
        k = min(n, 128); r += struct.pack("b", 1 - k) + b"\xff"; n -= k
    return r
r = packed(W)
(out / "psd.psd").write_bytes(b"8BPS" + struct.pack(">H6xHIIHH", 1, 3, H, W, 8, 3) + struct.pack(">III", 0, 0, 0)
    + struct.pack(">H", 1) + struct.pack(">H", len(r)) * (H * 3) + r * (H * 3))
objs = [b"<</Type/Catalog/Pages 2 0 R>>", b"<</Type/Pages/Kids[3 0 R]/Count 1>>",
        b"<</Type/Page/Parent 2 0 R/MediaBox[0 0 595 842]/Resources<<>>/Contents 4 0 R>>", b"<</Length 0>>stream\n\nendstream"]
pdf, off = b"%PDF-1.5\n", []
for i, o in enumerate(objs, 1): off.append(len(pdf)); pdf += b"%d 0 obj" % i + o + b"endobj\n"
x = len(pdf); pdf += b"xref\n0 5\n0000000000 65535 f \n" + b"".join(b"%010d 00000 n \n" % o for o in off)
(out / "ai.ai").write_bytes(pdf + b"trailer<</Size 5/Root 1 0 R>>\nstartxref\n%d\n%%%%EOF\n" % x)
with ThreadPoolExecutor(6) as p: list(p.map(job, JOBS))

# SMB Share Manager | OfficePreview.py
# Author: Najam Khalil
# Test Office previews with generated OOXML packages and the local browser fixture.

"""Run with python-docx, python-pptx, openpyxl and Node Playwright installed."""
import datetime
import io
import subprocess
import threading
from pathlib import Path

import docx
import openpyxl
import pptx
from pptx.util import Inches
import WebPreview as web


def add(name, document):
    stream = io.BytesIO()
    document.save(stream)
    path = "/Project%20files/Documents/"
    web.files[path + name] = stream.getvalue()
    web.folders[path].append(web.entry(name, size=stream.tell()))


picture = web.files["/Project%20files/Cover%20image.png"]
word = docx.Document()
word.add_heading("Quarterly overview", 1)
word.add_paragraph().add_run("<unsafe> & costs").bold = True
word.add_table(rows=1, cols=1).cell(0, 0).text = "Sales totals"
word.add_picture(io.BytesIO(picture), width=docx.shared.Inches(1))
add("Report.docx", word)

deck = pptx.Presentation()
slide = deck.slides.add_slide(deck.slide_layouts[0])
slide.shapes.title.text = "First slide"
slide = deck.slides.add_slide(deck.slide_layouts[5])
slide.shapes.title.text = "Second slide"
slide.shapes.add_picture(io.BytesIO(picture), Inches(1), Inches(2), Inches(2))
add("Pitch.pptx", deck)

book = openpyxl.Workbook()
book.active.title = "Summary"
book.active.append(["Sales", datetime.date(2025, 4, 22), 0.25, "=SUM(A2:A3)"])
book.active["C1"].number_format = "0%"
book.create_sheet("Hidden").sheet_state = "hidden"
lines = book.create_sheet("Lines")
for i in range(1, 205):
    lines.append(["Line " + str(i)])
add("Sales.xlsx", book)
web.folders["/Project%20files/Documents/"].append(web.entry("Broken.docx"))
web.files["/Project%20files/Documents/Broken.docx"] = b"corrupt package"

with web.ThreadingHTTPServer(("127.0.0.1", web.PORT), web.Handler) as server:
    threading.Thread(target=server.serve_forever, daemon=True).start()
    try:
        subprocess.run(["node", str(Path(__file__).with_suffix(".Tests.js"))], check=True)
    finally:
        server.shutdown()

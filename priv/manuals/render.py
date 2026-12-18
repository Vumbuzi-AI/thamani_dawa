"""Render current manual JSON for on-demand downloads and offline exports."""
import json
import sys
from datetime import date
from pathlib import Path
from xml.sax.saxutils import escape
from reportlab.platypus import SimpleDocTemplate, Paragraph, Spacer, Image, PageBreak, Table
from reportlab.graphics.barcode import createBarcodeDrawing
from reportlab.lib.styles import ParagraphStyle
from reportlab.lib.enums import TA_CENTER
from reportlab.lib.colors import HexColor
from reportlab.lib.utils import ImageReader

STATIC = Path(__file__).resolve().parents[1] / "static"
GREEN = HexColor('#203f16')
BODY = ParagraphStyle('Body', fontName='Helvetica', fontSize=10, leading=15, spaceAfter=10)
TITLE = ParagraphStyle('Title', parent=BODY, fontSize=27, leading=33, textColor=GREEN, spaceAfter=18)
HEAD = ParagraphStyle('Heading', parent=BODY, fontSize=17, leading=22, textColor=GREEN, spaceAfter=14)
CAPTION = ParagraphStyle('Caption', parent=BODY, alignment=TA_CENTER, fontSize=9, leading=12)
LABEL = ParagraphStyle('Label', parent=BODY, fontSize=6, leading=8)


def label_cell(cell):
    if cell is None:
        return ''
    name, values = cell
    if not isinstance(values, list):
        values = [values]
    parts = [escape(str(value)) for value in values if value is not None]
    return Paragraph(escape(name) + '<br/><b>' + '<br/>'.join(parts) + '</b>', LABEL)


def screen_contents(screen):
    if 'image' in screen:
        path = STATIC / screen['image'].lstrip('/')
        width, height = ImageReader(str(path)).getSize()
        scale = min(136 / width, 270 / height)
        return [Image(str(path), width=width * scale, height=height * scale)]

    label = screen['label']
    barcode = createBarcodeDrawing('ECC200DataMatrix', value=label['barcode'], width=45, height=45)
    rows = [[label_cell(cell) for cell in row] for row in label['rows']]
    rows.append([barcode, label_cell(label['rows'][1][0])])
    sheet = Table(rows, colWidths=[68, 68], style=[
        ('GRID', (0, 0), (-1, -1), 0.5, HexColor('#111111')),
        ('VALIGN', (0, 0), (-1, -1), 'TOP'),
        ('LEFTPADDING', (0, 0), (-1, -1), 4),
        ('RIGHTPADDING', (0, 0), (-1, -1), 4),
    ])
    return [Paragraph(escape(label['heading']), CAPTION), sheet]


def phone_flow(flow):
    screens = [
        screen_contents(screen) + [Spacer(1, 6), Paragraph(escape(screen['caption']), CAPTION)]
        for screen in flow['screens']
    ]
    heading = Paragraph(escape(flow['title']), HEAD) if flow['title'] else Spacer(1, 0)
    return [heading, Table([screens], colWidths=[165] * len(screens), style=[
        ('VALIGN', (0, 0), (-1, -1), 'TOP'),
        ('ALIGN', (0, 0), (-1, -1), 'CENTER'),
    ]), Spacer(1, 12)]


def frame(canvas, doc):
    canvas.setFillColor(GREEN)
    canvas.rect(0, 836, 595, 6, fill=1, stroke=0)
    canvas.drawImage(str(STATIC / 'images/manual/logo.png'), 44, 785, width=140, height=30, preserveAspectRatio=True, mask='auto')
    canvas.setStrokeColor(HexColor('#dddddd'))
    canvas.line(44, 40, 551, 40)
    canvas.setFillColor(HexColor('#777777'))
    canvas.setFont('Helvetica', 8)
    canvas.drawString(44, 27, f'User manual / {date.today().isoformat()} / API reference: /developers')
    canvas.drawRightString(551, 27, str(doc.page))


for role in [sys.argv[2]]:
    sections = json.loads((Path(sys.argv[1]) / f'{role}.json').read_text())
    target = Path(sys.argv[1]) / f'{role}.pdf'
    target.parent.mkdir(parents=True, exist_ok=True)
    doc = SimpleDocTemplate(str(target), pagesize=(595, 842), leftMargin=44, rightMargin=44, topMargin=85, bottomMargin=58, title=f'Thamani Dawa {role.title()} user manual', author='Thamani Dawa')
    story = [Paragraph(f'{role.title()} user manual', TITLE), Paragraph('Portal workflows and API integration', HEAD)]
    for i, section in enumerate(sections):
        if i:
            story.append(PageBreak())
        story.append(Paragraph(escape(section['title']), HEAD))
        if section.get('summary'):
            story.append(Paragraph(escape(section['summary']), BODY))
        for paragraph in section.get('paragraphs', []):
            story.append(Paragraph(escape(paragraph), BODY))
        for n, step in enumerate(section.get('steps', []), 1):
            story.append(Paragraph(f'{n:02d} / {escape(step)}', BODY))
        for term, meaning in section.get('terms', []):
            story.append(Paragraph(f'<b>{escape(term)}</b><br/>{escape(meaning)}', BODY))
        if section.get('path'):
            story.append(Paragraph('Portal page: ' + escape(section['path']), BODY))
        if section.get('image'):
            path = STATIC / section['image'].lstrip('/')
            if path.exists():
                w, h = ImageReader(str(path)).getSize()
                scale = min(507 / w, 320 / h)
                story.extend([Spacer(1, 10), Image(str(path), width=w * scale, height=h * scale)])
        for flow in section.get('phone_flows', []):
            story.extend(phone_flow(flow))
    doc.build(story, onFirstPage=frame, onLaterPages=frame)
    print(target)

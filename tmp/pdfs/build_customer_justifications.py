from pathlib import Path
from reportlab.pdfgen import canvas
from reportlab.lib.colors import HexColor, white
from reportlab.lib.pagesizes import A4
from reportlab.platypus import Paragraph
from reportlab.lib.styles import ParagraphStyle
from pypdf import PdfReader

ROOT = Path('/Users/vipulswarup/coding/mobile/eisenvaultappflutter')
OUT = ROOT / 'output/pdf/EisenVault_VAPT_Remediation_Justifications_Avendus.pdf'
OUT.parent.mkdir(parents=True, exist_ok=True)

items = [
    ('03', 'TRACE/DEBUG, Tomcat EOL and version disclosure',
     'Migration from the legacy EisenVault 5.2/Tomcat stack requires compatibility testing to avoid service disruption; version suppression and access restrictions provide interim mitigation only.',
     'Closure remains pending migration to a supported stack and verification that TRACE/DEBUG and associated version disclosure are disabled.'),
    ('06', 'Content Security Policy - unsafe directives',
     'CSP exceptions support legacy EisenVault Share functionality; removing unsafe-inline and unsafe-eval requires application changes and regression testing to preserve essential operations.',
     'The finding remains open pending removal of unsafe directives and validation of the revised CSP; a Tomcat upgrade alone will not resolve it.'),
    ('08', 'Outdated Apache/OpenSSL and version disclosure',
     'Updating the legacy Apache/OpenSSL stack requires planned infrastructure migration and compatibility validation; suppressing version banners is a separate configuration action.',
     'The finding remains open pending version-disclosure suppression, deployment of supported and patched components, and confirmatory testing.'),
    ('10', 'Improper error handling',
     'UAT remediation has been reported for duplicate-folder errors; closure requires captured evidence from the exact Account Opening Folder Share-proxy endpoint specified by the assessor.',
     'Retesting must confirm a generic duplicate-name message without exception, class or version disclosure; HTTP 409 is the preferred response.'),
]

W, H = A4
navy, teal = HexColor('#142D43'), HexColor('#087F82')
ink, muted = HexColor('#253746'), HexColor('#5D6E7B')
c = canvas.Canvas(str(OUT), pagesize=A4)
c.setTitle('EisenVault - VAPT Remediation Justifications for Avendus')
c.setAuthor('EisenVault')
c.setSubject('Open observations 3, 6, 8 and 10 - customer remediation justification')
c.setFillColor(navy)
c.rect(0, H-155, W, 155, fill=1, stroke=0)
c.setFillColor(HexColor('#82D6D1'))
c.setFont('Helvetica-Bold', 11)
c.drawString(42, H-40, 'EISENVAULT')
c.setFillColor(white)
c.setFont('Helvetica-Bold', 22)
c.drawString(42, H-78, 'VAPT remediation justifications')
c.setFont('Helvetica', 10)
c.drawString(42, H-103, 'Prepared for Avendus  |  27 October 2026')
c.setFillColor(HexColor('#C8D5DF'))
c.setFont('Helvetica', 9)
c.drawString(42, H-126, 'Security review observations 3, 6, 8 and 10')

style = ParagraphStyle('body', fontName='Helvetica', fontSize=10, leading=14.5, textColor=ink)
small = ParagraphStyle('small', fontName='Helvetica', fontSize=8.5, leading=12, textColor=muted)
title = ParagraphStyle('title', fontName='Helvetica-Bold', fontSize=11, leading=14, textColor=navy)

def para(text, x, top, width, st):
    p = Paragraph(text, st)
    _, h = p.wrap(width, H)
    p.drawOn(c, x, top-h)
    return top-h

y = para('All four observations remain <b>Open</b> in the supplied report. These statements explain remediation dependencies and pending validation; they do not assert closure.', 42, H-176, W-84, small)-20
for number, heading, first, second in items:
    c.setFillColor(teal)
    c.roundRect(42, y-24, 30, 24, 4, fill=1, stroke=0)
    c.setFillColor(white)
    c.setFont('Helvetica-Bold', 11)
    c.drawCentredString(57, y-16, number)
    top = para(heading, 84, y-3, W-126, title)-10
    top = para(first, 84, top, W-126, style)-6
    top = para(second, 84, top, W-126, style)
    y = top-18
    if number != '10':
        c.setStrokeColor(HexColor('#DBE3E9'))
        c.line(84, y+5, W-42, y+5)

assert y > 90, f'Content overlaps footer: {y}'
c.setStrokeColor(HexColor('#DBE3E9'))
c.line(42, 75, W-42, 75)
para('Basis: supplied 2026 security review and implementation update. Report scope: UAT. Remediation statements remain subject to confirmatory testing.', 42, 63, W-84, small)
c.setFont('Helvetica', 8)
c.setFillColor(muted)
c.drawString(42, 25, 'EisenVault | Customer communication')
c.drawRightString(W-42, 25, '1 / 1')
c.save()

r = PdfReader(str(OUT))
text = '\n'.join(p.extract_text() for p in r.pages)
assert len(r.pages) == 1
assert 'alfresco' not in text.lower()
assert 'alfresco' not in str(r.metadata).lower()
for term in ['TRACE/DEBUG', 'unsafe-inline', 'Apache/OpenSSL', 'HTTP 409', 'Open']:
    assert term in text, term
print(OUT)
print('Verified: one page, required concerns included, terminology checked.')

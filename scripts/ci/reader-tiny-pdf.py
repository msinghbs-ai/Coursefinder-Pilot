# CF-247 s1831: writes a one-page PDF printing two lines, as the request body /page-text-v1 takes (base64 capture and its SHA-256), for the
# reader container smoke test (.github/workflows/cloudflare-reader-preflight.yml). Standard library only; nothing is fetched.
import base64, hashlib, json, sys
text = [b"Session 1 commences 1 March 2027", b"CRICOS 012345A"]
stream = b"BT /F1 12 Tf 72 720 Td (" + text[0] + b") Tj 0 -20 Td (" + text[1] + b") Tj ET"
objs = [b"<< /Type /Catalog /Pages 2 0 R >>", b"<< /Type /Pages /Kids [3 0 R] /Count 1 >>",
        b"<< /Type /Page /Parent 2 0 R /MediaBox [0 0 612 792] /Contents 4 0 R /Resources << /Font << /F1 5 0 R >> >> >>",
        b"<< /Length " + str(len(stream)).encode() + b" >>\nstream\n" + stream + b"\nendstream",
        b"<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>"]
pdf, offsets = b"%PDF-1.4\n", []
for i, o in enumerate(objs, 1):
    offsets.append(len(pdf)); pdf += str(i).encode() + b" 0 obj\n" + o + b"\nendobj\n"
xref = len(pdf)
pdf += b"xref\n0 " + str(len(objs) + 1).encode() + b"\n0000000000 65535 f \n" + b"".join(b"%010d 00000 n \n" % x for x in offsets)
pdf += b"trailer\n<< /Size " + str(len(objs) + 1).encode() + b" /Root 1 0 R >>\nstartxref\n" + str(xref).encode() + b"\n%%EOF\n"
json.dump({"capture": base64.b64encode(pdf).decode(), "sha": hashlib.sha256(pdf).hexdigest()}, open(sys.argv[1], "w"))

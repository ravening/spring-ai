package com.example.bankazure.report;

import java.io.ByteArrayOutputStream;
import java.io.IOException;
import java.nio.charset.StandardCharsets;
import java.util.ArrayList;
import java.util.List;

/**
 * Minimal dependency-free text PDF writer (PDF 1.4, Helvetica, one content stream per
 * page). Enough for plain-text tax summaries: no images, no fancy styling. Lines longer
 * than the page width are wrapped; each page holds {@code linesPerPage} lines.
 */
public final class SimplePdfWriter {

    private static final int PAGE_WIDTH_PT = 595;   // A4
    private static final int PAGE_HEIGHT_PT = 842;
    private static final int MARGIN_PT = 50;
    private static final int FONT_SIZE = 10;
    private static final int LINE_HEIGHT = 14;

    private SimplePdfWriter() {
    }

    public static byte[] write(String title, List<String> lines) {
        int linesPerPage = (PAGE_HEIGHT_PT - 2 * MARGIN_PT) / LINE_HEIGHT;
        List<String> wrapped = new ArrayList<>();
        if (title != null && !title.isBlank()) {
            wrapped.addAll(wrap(title, 95));
            wrapped.add("");
        }
        for (String line : lines) {
            wrapped.addAll(wrap(line == null ? "" : line, 105));
        }
        List<List<String>> pages = new ArrayList<>();
        for (int i = 0; i < wrapped.size(); i += linesPerPage) {
            pages.add(wrapped.subList(i, Math.min(wrapped.size(), i + linesPerPage)));
        }
        if (pages.isEmpty()) {
            pages.add(List.of());
        }

        ByteArrayOutputStream out = new ByteArrayOutputStream();
        List<Integer> objectOffsets = new ArrayList<>();
        // Object numbering: 1 catalog, 2 pages, 3 font, then per page: page obj + content obj.
        int pageCount = pages.size();
        int firstPageObj = 4;
        int totalObjects = 3 + pageCount * 2;
        try {
            writeAscii(out, "%PDF-1.4\n%\u00E2\u00E3\u00CF\u00D3\n");
            objectOffsets.add(out.size());
            writeAscii(out, "1 0 obj\n<< /Type /Catalog /Pages 2 0 R >>\nendobj\n");

            StringBuilder kids = new StringBuilder();
            for (int p = 0; p < pageCount; p++) {
                kids.append(firstPageObj + p * 2).append(" 0 R ");
            }
            objectOffsets.add(out.size());
            writeAscii(out, "2 0 obj\n<< /Type /Pages /Kids [" + kids.toString().trim()
                    + "] /Count " + pageCount + " >>\nendobj\n");

            objectOffsets.add(out.size());
            writeAscii(out, "3 0 obj\n<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>\nendobj\n");

            for (int p = 0; p < pageCount; p++) {
                int pageObj = firstPageObj + p * 2;
                int contentObj = pageObj + 1;
                objectOffsets.add(out.size());
                writeAscii(out, pageObj + " 0 obj\n<< /Type /Page /Parent 2 0 R "
                        + "/MediaBox [0 0 " + PAGE_WIDTH_PT + " " + PAGE_HEIGHT_PT + "] "
                        + "/Resources << /Font << /F1 3 0 R >> >> /Contents " + contentObj + " 0 R >>\nendobj\n");

                String content = buildContent(pages.get(p));
                byte[] contentBytes = content.getBytes(StandardCharsets.ISO_8859_1);
                objectOffsets.add(out.size());
                writeAscii(out, contentObj + " 0 obj\n<< /Length " + contentBytes.length + " >>\nstream\n");
                out.write(contentBytes);
                writeAscii(out, "endstream\nendobj\n");
            }

            int xrefOffset = out.size();
            StringBuilder xref = new StringBuilder();
            xref.append("xref\n0 ").append(totalObjects + 1).append('\n');
            xref.append("0000000000 65535 f \n");
            for (int i = 0; i < totalObjects; i++) {
                xref.append(String.format("%010d 00000 n \n", objectOffsets.get(i)));
            }
            xref.append("trailer\n<< /Size ").append(totalObjects + 1)
                    .append(" /Root 1 0 R >>\nstartxref\n").append(xrefOffset).append("\n%%EOF\n");
            writeAscii(out, xref.toString());
            return out.toByteArray();
        } catch (IOException ex) {
            throw new IllegalStateException("Failed to build PDF", ex);
        }
    }

    private static String buildContent(List<String> lines) {
        StringBuilder sb = new StringBuilder();
        sb.append("BT\n/F1 ").append(FONT_SIZE).append(" Tf\n")
                .append(LINE_HEIGHT).append(" TL\n")
                .append(MARGIN_PT).append(' ').append(PAGE_HEIGHT_PT - MARGIN_PT).append(" Td\n");
        for (String line : lines) {
            sb.append('(').append(escape(line)).append(") Tj\nT*\n");
        }
        sb.append("ET\n");
        return sb.toString();
    }

    private static String escape(String text) {
        StringBuilder sb = new StringBuilder();
        for (char c : text.toCharArray()) {
            if (c == '(' || c == ')' || c == '\\') {
                sb.append('\\').append(c);
            } else if (c < 32 || c > 126) {
                sb.append(String.format("\\%03o", (int) c));
            } else {
                sb.append(c);
            }
        }
        return sb.toString();
    }

    private static List<String> wrap(String line, int maxChars) {
        List<String> result = new ArrayList<>();
        String remaining = line;
        while (remaining.length() > maxChars) {
            int cut = remaining.lastIndexOf(' ', maxChars);
            if (cut < maxChars / 2) {
                cut = maxChars;
            }
            result.add(remaining.substring(0, cut));
            remaining = remaining.substring(cut).stripLeading();
        }
        result.add(remaining);
        return result;
    }

    private static void writeAscii(ByteArrayOutputStream out, String text) throws IOException {
        out.write(text.getBytes(StandardCharsets.ISO_8859_1));
    }
}

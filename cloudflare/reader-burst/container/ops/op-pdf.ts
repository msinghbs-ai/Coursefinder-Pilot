// Untether-Core C1 (COORD-S1 UI-24 §1 option A, the UI-20 precedent): the one PDF prover, shared. The container image already copies
// supabase/functions/coverage-sweep/pdf.ts and entry-pdf-scope.ts byte for byte into ./reader/ beside the operations (container/Dockerfile), so the PDF
// cell grid reads a stored PDF's proven cells exactly as the AER table readers prove them (ruled-cells-v1): pdfTableCells runs pdfTables' own grids and
// gridRows proof once and gives each proven cell's ruled box; pdfBoxText re-slices a box from the same items; clipRunningFooter is today's generic
// footer clipping. No second copy of the prover. The specs build the same layout (fee-compare.mjs loadOps, SHARED_READERS).
export { PDF_METHOD, pdfBoxText, pdfTableCells, type PdfCell, type PdfCellBox, type PdfCellResult, type PdfCellTable, type PdfPage } from "./pdf.ts";
export { clipRunningFooter } from "./entry-pdf-scope.ts";

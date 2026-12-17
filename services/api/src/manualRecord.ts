import { Resvg } from "@resvg/resvg-js";
import { existsSync } from "node:fs";

// A business slip with no photo still has to reach the accountant, or it can
// never be claimed. This draws a plain, honest record of what was entered:
// it says in its own header that it is a manual entry, not a receipt.

export type ManualRecordInput = {
  uid: string;
  merchant: string;
  occurredAt: number;
  amountMinor: number;
  currency: string;
  category?: string | null;
  paidWith?: string | null;
  note?: string | null;
  bankRef?: string | null;
};

const FONT_FILES = [
  "/usr/share/fonts/truetype/dejavu/DejaVuSans.ttf",
  "/usr/share/fonts/truetype/dejavu/DejaVuSans-Bold.ttf",
].filter((path) => existsSync(path));

function escapeXml(value: string): string {
  return value
    .replace(/&/g, "&amp;")
    .replace(/</g, "&lt;")
    .replace(/>/g, "&gt;")
    .replace(/"/g, "&quot;");
}

export function formatAmount(amountMinor: number, currency = "ILS"): string {
  const symbol = currency === "ILS" ? "₪" : `${currency} `;
  const sign = amountMinor < 0 ? "-" : "";
  const abs = Math.abs(amountMinor);
  const whole = Math.floor(abs / 100).toLocaleString("en-US");
  const cents = String(abs % 100).padStart(2, "0");
  return `${sign}${symbol}${whole}.${cents}`;
}

export function formatDate(ms: number): string {
  // Israel time, which is what the accountant files by.
  return new Intl.DateTimeFormat("en-GB", {
    timeZone: "Asia/Jerusalem",
    day: "2-digit",
    month: "2-digit",
    year: "numeric",
    hour: "2-digit",
    minute: "2-digit",
  }).format(new Date(ms));
}

export function renderManualRecordSvg(input: ManualRecordInput): string {
  const rows: [string, string][] = [
    ["Supplier / ספק", input.merchant || "—"],
    ["Date / תאריך", formatDate(input.occurredAt)],
    ["Amount / סכום", formatAmount(input.amountMinor, input.currency)],
  ];
  if (input.category) rows.push(["Category / קטגוריה", input.category]);
  if (input.paidWith) rows.push(["Paid with / אמצעי תשלום", input.paidWith]);
  if (input.bankRef) rows.push(["Bank ref / אסמכתא", input.bankRef]);
  if (input.note) rows.push(["Note / הערה", input.note.slice(0, 80)]);

  const width = 900;
  const top = 230;
  const rowHeight = 74;
  const height = top + rows.length * rowHeight + 190;

  const lines = rows
    .map(([label, value], i) => {
      const y = top + i * rowHeight;
      return `
      <text x="60" y="${y}" font-size="22" fill="#6b6b6b">${escapeXml(label)}</text>
      <text x="60" y="${y + 36}" font-size="32" fill="#111">${escapeXml(value)}</text>`;
    })
    .join("");

  return `<svg xmlns="http://www.w3.org/2000/svg" width="${width}" height="${height}" viewBox="0 0 ${width} ${height}" font-family="DejaVu Sans, Arial Hebrew, Arial, sans-serif">
  <rect width="100%" height="100%" fill="#ffffff"/>
  <rect x="24" y="24" width="${width - 48}" height="${height - 48}" fill="none" stroke="#111" stroke-width="3" stroke-dasharray="10 6"/>
  <text x="60" y="100" font-size="40" font-weight="bold" fill="#111">Business expense record</text>
  <text x="60" y="148" font-size="30" fill="#111">רישום הוצאה עסקית — הוזן ידנית</text>
  <line x1="60" y1="175" x2="${width - 60}" y2="175" stroke="#111" stroke-width="2"/>
  ${lines}
  <text x="60" y="${height - 110}" font-size="21" fill="#444">Entered by hand in Spindle. No original receipt image was attached.</text>
  <text x="60" y="${height - 78}" font-size="21" fill="#444">לא צורפה קבלה מקורית. רישום זה הוא תיעוד ידני של ההוצאה</text>
  <text x="60" y="${height - 46}" font-size="17" fill="#888">Ref ${escapeXml(input.uid)}</text>
</svg>`;
}

export function renderManualRecordPng(input: ManualRecordInput): Uint8Array {
  const svg = renderManualRecordSvg(input);
  const resvg = new Resvg(svg, {
    font: {
      fontFiles: FONT_FILES,
      loadSystemFonts: FONT_FILES.length === 0,
      defaultFontFamily: FONT_FILES.length > 0 ? "DejaVu Sans" : "Arial",
    },
    fitTo: { mode: "original" },
  });
  return resvg.render().asPng();
}

export function normalizeBarcode(raw: string): string | null {
  const code = raw.trim();
  return /^\d{8,14}$/.test(code) ? code : null;
}

/**
 * Equivalent GTIN spellings, most specific first. UPC-A (12) = EAN-13 with a leading 0 = GTIN-14 with "00".
 * VisionKit reports UPC-A as EAN-13; OFF and USDA store either form.
 */
export function barcodeVariants(code: string): string[] {
  const out: string[] = [code];
  const add = (c: string) => {
    if (!out.includes(c)) out.push(c);
  };
  if (code.length === 12) {
    add(`0${code}`);
    add(`00${code}`);
  } else if (code.length === 13) {
    if (code.startsWith('0')) add(code.slice(1));
    add(`0${code}`);
  } else if (code.length === 14 && code.startsWith('0')) {
    add(code.slice(1));
    if (code.startsWith('00')) add(code.slice(2));
  }
  return out;
}

export function barcodeKey(code: string): string {
  return code.replace(/^0+/, '');
}

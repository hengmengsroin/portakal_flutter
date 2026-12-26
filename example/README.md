# 🍊 Portakal Print Lab

Interactive Flutter developer utility featuring a **20-use-case gallery**, **virtual byte-stream lab** and separate **physical printer validation bench**. The gallery opens in virtual-first mode (no hardware discovery or print).

---

## 1. Running the Example Application

Launch the application on your preferred desktop, mobile, or web target:

```bash
# macOS Desktop
flutter run -d macos

# Browser: virtual-only mode; direct printer transport is disabled
flutter run -d chrome

# Windows Desktop
flutter run -d windows

# Android / iOS (requires Bluetooth permissions configured)
flutter run -d <device-id>
```

---

## 2. Example Use Case Gallery

The gallery contains **20 realistic, copyable printing templates** across 8 domains. Every example demonstrates the canonical **Preview-Before-Print** workflow:

```
Example Template (LabelBuilder)
       ↓
builder.resolve() (Immutable ResolvedLabel)
       ├── LabelPreview.resolved(job) (Flutter Visual Preview)
       └── compileExample(protocol, job) (Raw Uint8List Command Bytes)
             ↓
       Raw Byte & Hex Inspector / Hardware Print
```

### Use Case Catalog

| Category | Example | Media Size | Key Features | Tested Protocols |
| :--- | :--- | :--- | :--- | :--- |
| **Getting Started** | [Simple Text & Frame](lib/src/examples/general/simple_text_example.dart) | 60×40mm | Text positioning, bounding frame, divider line, QR code | TSC, ZPL, EPL, CPCL, DPL, IPL, SBPL |
| **Retail** | [Retail Product Price Label](lib/src/examples/retail/retail_price_label.dart) | 40×30mm | Store branding, bold price emphasis, SKU, EAN-13 barcode | TSC, ZPL, EPL, CPCL, DPL, IPL, SBPL |
| **Retail** | [Promotion & Discount Tag](lib/src/examples/retail/retail_promotion_label.dart) | 50×40mm | Reverse header, strike-through line composition, discount badge, Code128 | TSC, ZPL, EPL, CPCL |
| **Pharmacy** | [Medicine Price & Batch Label](lib/src/examples/pharmacy/medicine_price_label.dart) | 50×30mm | Amoxicillin dosage, batch ID, expiry date, price, Code128 | TSC, ZPL, EPL, CPCL, DPL, IPL, SBPL |
| **Pharmacy** | [Prescription Dosage & Usage Label](lib/src/examples/pharmacy/medicine_usage_label.dart) | 70×50mm | Patient name, dosage frequency, treatment duration, Rx QR code | TSC, ZPL, EPL, CPCL, DPL, IPL, SBPL |
| **Pharmacy** | [Warehouse Expiry Alert Label](lib/src/examples/pharmacy/expiry_stock_label.dart) | 60×40mm | Reverse alert banner, large expiration date, stock quantity, Code128 | TSC, ZPL, EPL, CPCL |
| **Restaurant** | [Kitchen Order Ticket (KOT)](lib/src/examples/restaurant/kitchen_ticket.dart) | 80mm Cont. | Large table ID, order timestamp, item modifiers, allergy alert box | TSC, ZPL, EPL, CPCL, DPL, IPL, SBPL |
| **Restaurant** | [Customer Dining Receipt](lib/src/examples/restaurant/customer_receipt.dart) | 80mm Cont. | Column alignment, itemized totals, tax calculation, e-invoice QR | TSC, ZPL, EPL, CPCL, DPL, IPL, SBPL |
| **Warehouse** | [Warehouse Location Bin Label](lib/src/examples/warehouse/location_bin_label.dart) | 100×50mm | Large bin ID (B12), aisle/rack hierarchy, Code128 rack barcode | TSC, ZPL, EPL, CPCL, DPL, IPL, SBPL |
| **Warehouse** | [Inventory Item & Lot Tag](lib/src/examples/warehouse/inventory_item_label.dart) | 80×50mm | SKU, lot identifier, package quantity, Code128, WMS asset QR | TSC, ZPL, EPL, CPCL, DPL, IPL, SBPL |
| **Logistics** | [Cross-Border Shipping Label](lib/src/examples/logistics/shipping_label.dart) | 100×150mm | Sender/consignee boxes, hub routing block, Code128, tracking QR | TSC, ZPL, EPL, CPCL, DPL, IPL, SBPL |
| **Logistics** | [Compact Parcel Routing Tag](lib/src/examples/logistics/small_parcel_label.dart) | 60×40mm | Large destination hub code (DEST: KPC), route ID, parcel weight | TSC, ZPL, EPL, CPCL, DPL, IPL, SBPL |
| **Tickets & Badges** | [Conference Admission Ticket](lib/src/examples/tickets/event_ticket.dart) | 80×50mm | Event branding, date/time, hall/seat, ticket number, gate QR | TSC, ZPL, EPL, CPCL, DPL, IPL, SBPL |
| **Tickets & Badges** | [Service Queue Number Ticket](lib/src/examples/tickets/queue_ticket.dart) | 60mm Cont. | Oversized queue number (A-042), wait time, position, timestamp | TSC, ZPL, EPL, CPCL, DPL, IPL, SBPL |
| **Tickets & Badges** | [Visitor Attendance Badge](lib/src/examples/tickets/visitor_badge.dart) | 80×50mm | High-contrast reverse header, visitor/host details, validity date, QR | TSC, ZPL, EPL, CPCL |
| **Asset Management** | [IT Hardware Asset Tag](lib/src/examples/asset/asset_tag.dart) | 50×25mm | Reverse property banner, asset serial ID, department, asset QR | TSC, ZPL, EPL, CPCL |
| **General / Advanced** | [Structured Table & Column Layout](lib/src/examples/general/table_layout_example.dart) | 80×90mm | Multi-column table layout, mixed fixed/flex columns, alignment, divider thickness, Code128 | TSC, ZPL, EPL, CPCL, DPL, IPL, SBPL, Star PRNT, ESC/POS |
| **General / Advanced** | [Commercial Invoice](lib/src/examples/general/invoice_example.dart) | 80×100mm | Corporate header, multi-row line items, calculation totals, barcode, QR | TSC, ZPL, EPL, CPCL, DPL, IPL, SBPL |
| **General / Advanced** | [Monochrome Logo & Branding](lib/src/examples/general/bitmap_logo_example.dart) | 60×40mm | Embedded 64×64 1-bit monochrome raster bitmap, barcode, QR | TSC, ZPL, EPL, CPCL, ESC/POS, Star PRNT |
| **General / Advanced** | [Multilingual & International Text](lib/src/examples/general/unicode_text_example.dart) | 70×50mm | English, French accents, Khmer, Japanese scripts with encoding guidance | ZPL (UTF-8) |

---

## 3. Developer Features in Detail Page

Each example screen offers:
- **Visual Preview (`LabelPreview.resolved`)**: Live canvas rendering with zoom and DPI resolution scaling.
- **Protocol Compiler & Code Generator**: Switch between all 9 printer languages (`TSC`, `ESC/POS`, `ZPL`, `EPL`, `CPCL`, `DPL`, `IPL`, `SBPL`, `Star PRNT`).
- **Honest Unsupported Feature UX**: Reports protocol limitations (e.g. geometric boxes on ESC/POS stream printers) using `UnsupportedFeaturePolicy.throwError`.
- **Raw Byte Inspector**: Displays exact byte counts, formatted hex dumps (`0000: 1B 40 ...`), ASCII diagnostic interpretation, and clipboard copy.
- **Virtual testing**: Open the exact compiled bytes in the Virtual Print Lab. No hardware is contacted.
- **Physical testing**: Open the approved template in the hardware bench; explicitly discover/connect, then print its custom case. The bytes are snapshotted and hash-checked. Transport acceptance is not a physical PASS.

---

## 4. Virtual Print Lab (no printer needed)

Use the lab icon in the gallery header or **Test in Virtual Print Lab** from any compilable template.

1. Paste hexadecimal byte pairs, import a local binary printer file, or start with the exact compiled template.
2. Inspect byte count, SHA-256 and the bounded hex preview. Select a known protocol and receipt width fallback.
3. Review raw-byte reconstruction fidelity and diagnostics. TSC/TSPL, CPCL and ESC/POS are supported in the current byte preview subset. ZPL supports the explicit-size single-label raster subset (^GFA hex and comma padding). Other ZPL fields, encodings, and protocols are reported as unsupported rather than reconstructed speculatively. The declared parser DPI is shown, not overridden.
4. Simulate normal, rejected-before-write and lost-acknowledgement outcomes using Core's actual `writePrintJob` with an in-memory transport. No printer discovery, Bluetooth, USB, network requests or physical output. A lost acknowledgement does not trigger a replay.
5. Export exact binary bytes or simulated SVG (desktop/web); Copy Hex remains available on mobile. Input is limited to 2 MiB and visual reconstruction is skipped above 256 KiB to keep testing bounded. Unsupported reconstruction does not prevent byte inspection or virtual transmission.

Importing arbitrary bytes never creates a physical send action. Use the original compiled-template physical flow for deliberate hardware verification.

## 5. Hardware Validation Bench

Tap the **Hardware Validation Bench** icon in the gallery, or **Open Physical Printer Bench** on a template. Connect an appropriate printer, stop discovery, choose a case and explicitly press Print. A template launched from the gallery appears as an additional case only for its selected protocol; no bytes are sent on navigation. The bench isolates evidence per printer/protocol and prevents overlapping transmissions. If a transfer fails, inspect physical output before choosing to print again. Physical transport is unavailable on web.

```
1. Select Protocol (ESC/POS, TSC, ZPL, EPL, CPCL, DPL, IPL, SBPL, Star PRNT)
        ↓
2. Connect Printer (Bluetooth Low Energy / USB / Network Transport)
        ↓
3. Run D00 Capability Probe
        ↓
4. Execute Protocol Feature Cases (Text, Code Pages, Barcode, QR, Raster, Copies)
        ↓
5. Scan & Verify Payloads (Physical Barcode Reader / Visual Inspection)
        ↓
6. Export Verified Session JSON (Telemetry, Diagnostics, Golden SHAs)
```

### Printer calibration and diagnostics

Open **Printer profile & preview calibration** in Virtual Print Lab.
Choose a reusable catalog profile or a virtual 203/300 DPI TSPL profile;
override dots/mm, explicit polarity and virtual chunk size. Apps may also
pass a custom immutable `PrinterProfile` as `initialProfile` when opening
the lab. The profile's fixed media and printhead limits inform clipping
warnings. These values are session-local, not persisted by the example.

Expand **Layout and barcode diagnostics** to check geometry and code
layout. Warnings are heuristic: raster-embedded QR/barcodes, printer fonts,
optical readability and physical printing still need an actual scan/device
test. Virtual elapsed time and B/s measure only the in-memory simulated
sink; the physical bench shows transport B/s only after a successful write,
not paper-printing speed. Profile settings never auto-send, rewrite imported
bytes, or alter the approved physical bench transport.

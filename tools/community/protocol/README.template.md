# WildStar client protocol reference

*A Bezgelor community resource.* Bezgelor is a WildStar server emulator written in Elixir. While building
it we needed a protocol reference we could check, so we derived one from the retail client and are
publishing it for everyone working on WildStar emulation: NexusForever, Bezgelor, and whatever comes next.

**Built on NexusForever.** This work stands on the years the
[NexusForever](https://github.com/NexusForever/NexusForever) project spent mapping WildStar's network
protocol. Their message models, opcode names and field semantics made it possible: nearly every name in
these pages is theirs, and their models line up with the client's layouts exactly for {{V_MATCH}} of the
{{V_TOTAL}} message directions we compared. Without them we would have had nothing to compare the
client against. We are grateful for that work, and this reference is meant as a thank-you and a
companion to it, not a replacement.

This reference describes the wire layout of all **{{N_MSGS}} game messages** the retail client
registers ({{N_S2C}} server→client, {{N_C2S}} client→server, {{N_BOTH}} of them registered in both
directions). For each message it gives every field in wire order, with its width in bits, how arrays,
optional blocks and unions are encoded, and which earlier field controls them. Field names come from
NexusForever where its models line up with the client. {{N_NAMED}} messages have a name;
{{N_UNNAMED}} do not, and they are documented anyway, with hints.

- [Message index](index.md): every message by family, with direction and confidence.
- Family pages in [families/](families/): field tables and structure pseudocode.
- [Shared structures](structs.md): nested structures referenced from the field tables.
- [Layout notes](layout-notes.md): the places where the client's layouts differ from NexusForever's
  models as they were on the date below, offered back in case they are useful.
- [Unnamed messages](unknown-messages.md): the {{N_UNNAMED}} ids nobody has named yet, with layouts and hints.
- [messages.json](messages.json): everything above in machine-readable form, for code generators.

Generated {{DATE}}.

Where Bezgelor's own code differs from NexusForever's, and why, is on
[Where Bezgelor's messages differ](../../protocol_deviations.md).

## Provenance

The layouts are **derived from the client's own message serializers**. WildStar registers each message
id with a size function, a writer (pack) for messages it sends, and a reader (unpack) for messages it
receives (client build 16042, `WildStar64.exe`). A generator decompiled each of those functions, plus
every function they call to (de)serialize nested structures, and turned them into field lists: the order
of the bit-stream reads or writes, the width of each, the loops and the field that bounds them, the
pointer tables that select union cases and the field that indexes them.

Each extracted layout was then **checked against the client itself**: the client's own reader or writer
was run under a CPU emulator (Unicorn), fed data shaped exactly as the layout predicts, and required to
read or write that sequence and nothing else. More on this under [Verification](#verification).

Names are joined from [NexusForever](https://github.com/NexusForever/NexusForever)'s message models by
aligning their `Write`/`Read` methods with the client layout. Where NexusForever's widths or structure
differ from what the client's serializer does, the layout shown here is the client's, because that is
the side we could verify mechanically, and the difference is recorded in
[layout-notes.md](layout-notes.md) in case it is useful to NexusForever and others.

**No client code or data is included here.** These pages contain only facts about the wire format
(field order, widths, encodings) and the names the community has already given those fields. No
decompiled code, disassembly, binary excerpts or game data tables are reproduced.

## Conventions

### Bit packing

A message payload is a **bit stream**. Fields are written one after another with **no padding or
alignment between them**: a 3-bit field is followed immediately by the next field's first bit, even in
the middle of a byte. Within the stream:

- Bits fill each byte from the **least significant bit** (bit 0) to the most significant (bit 7), then
  continue in the next byte.
- A value of *N* bits is written **least significant bit first**. So multi-byte values come out
  little-endian, and an 8-, 16-, 32- or 64-bit value that happens to start on a byte boundary is plain
  little-endian bytes.
- The last byte is padded with zero bits. Nothing else is padded unless a table says *aligned* or
  *(align)*. Only the encrypted/packed wrapper messages do that.

Worked example: a 3-bit value 5, a 14-bit value 0x1234, then the wide string `"Hi"`:

| Bits (stream position) | Field | Value | Bits, LSB first |
|---|---|---|---|
| 0-2 | 3-bit field | 5 | `1 0 1` |
| 3-16 | 14-bit field | 0x1234 | `0 0 1 0 1 1 0 0 0 1 0 0 1 0` |
| 17 | string "extended length" flag | 0 | `0` |
| 18-24 | string length, 7 bits | 2 | `0 1 0 0 0 0 0` |
| 25-40 | `'H'`, 16 bits | 0x0048 | `0 0 0 1 0 0 1 0 0 0 0 0 0 0 0 0` |
| 41-56 | `'i'`, 16 bits | 0x0069 | `1 0 0 1 0 1 1 0 0 0 0 0 0 0 0 0` |
| 57-63 | padding | 0 | |

Resulting bytes: `a5 91 08 90 00 d2 00 00`. For example, byte 0 holds stream bits 0-7 = `1 0 1 | 0 0 1 0 1`
(bit 0 first), which is `0b10100101` = `0xa5`.

### Encodings

| Type (in the tables) | Bits | Encoding |
|---|---|---|
| `uint` | as given | Unsigned integer, the given number of bits. Signed values are sent as their two's-complement bits truncated to the width. The client's in-memory type is kept in `messages.json` (`client_type`). |
| `bool` | 1 | Client→server only: the client sends `value != 0` as one bit. |
| `float` | 32 | IEEE-754 single precision, as a 32-bit value. |
| `wstring` | 1+7/15+16·n | One flag bit; if 0 the length *n* follows in 7 bits, if 1 in 15 bits; then *n* UTF-16LE code units of 16 bits each. No terminator. |
| `string` | 1+7/15+8·n | Same as `wstring` with 8-bit characters. |
| `wstring_z` | 16+16·(n+1) | Client→server only: a 16-bit count that **includes** a terminating NUL, then that many 16-bit units, the last being 0. (NexusForever: `WriteStringFixed`/`ReadWideStringFixed`.) |
| `bytes` | 8·n | *n* raw bytes, still bit-packed (each byte is 8 bits at the current bit position). An array of integers read as raw bytes has the same wire format as the integers written one by one. |
| `bytes (aligned)` | 0-7 + 8·n | The stream first skips to the next byte boundary, then copies *n* bytes. |
| `array` | var | The element fields repeated *count* times. *count* is an earlier field (named in the Notes column) or a constant. A count field is just a `uint` of the given width: its width limits the array length. |
| `union` | var | One of several layouts, chosen by the value of an earlier field (the *discriminant*). The cases are listed under the table. A value with no case is rejected by the client. |
| `optional` | var | A block present only when an earlier field passes the test given (for example `!= 0`), with an *otherwise* block in some cases. |
| struct link | var or fixed | A nested structure from [structs.md](structs.md), written inline. There is no length prefix or alignment. |

Packed (16-bit) floats and the like have no separate primitive in the client's serializer: they are
plain `uint` fields that game code converts.

## Framing and encryption

This reference covers message *payloads*. The framing around them is documented in NexusForever
(`NexusForever.Network/Packet`, `GameSession`) and Bezgelor (`BezgelorProtocol.Framing`,
`BezgelorCrypto.PacketCrypt`). In brief:

- **TCP frame:** `u32 size` (little-endian; counts the whole frame including this 6-byte header),
  `u16 opcode` (the message id), then the payload bit stream, which starts on a byte boundary and is
  zero-padded to a whole byte.
- **Encrypted wrappers:** after the handshake, most traffic travels inside wrapper messages:
  `ServerAuthEncrypted` (0x0076, from the auth/realm server), `ServerRealmEncrypted` (0x03DC, from the
  world server), `ClientEncrypted` (0x0244), and the unencrypted `ClientPacked` (0x025C) and
  `ClientPackedWorld` (0x038C, which has a 5-bit value first). Their payload is **byte-aligned**: a
  `u32` length that counts itself (so payload = length − 4 bytes) followed by the data. Once decrypted,
  the data is again `u16 opcode` + payload bit stream. The client actually reads the length by peeking
  it and copying the whole length-prefixed buffer; the wire result is the same.
- **Network messages:** ids 0x0000 (ping), 0x0001 (pong) and 0x0002 belong to the
  client's network layer, not the game message table, and are not in this reference. They always
  travel bare, never inside a wrapper, on the realm and the world connection. The ping and the pong
  carry one byte, a number below 20; the server answers each ping at once with a pong carrying the
  same number. The client sends its next ping only after that pong, at most every 500 ms, and
  measures its round-trip time from it.
- **Cipher:** a custom stream cipher keyed from the client build (auth/realm) or the session key
  (world). See NexusForever's `PacketEncryption` or Bezgelor's `BezgelorCrypto.PacketCrypt`.

## Reading the tables

Each message section gives a table per direction:

| Column | Meaning |
|---|---|
| `#` | Field index in wire order. Nested items are numbered `5.0`, `5.1` (elements of array 5), `7.then.0` (inside optional block 7), and so on. |
| Name | NexusForever's name when the fields line up exactly; otherwise a placeholder such as `Field3`, `Entries`, `Variant` or `Optional`, or the structure name. Placeholders are not claims about meaning. |
| Type | See [Encodings](#encodings). Structure names link to [structs.md](structs.md). |
| Bits | Wire width. `var` means it depends on the data. For structures with a fixed size, the total. |
| Notes | What controls arrays, unions and optional blocks, and **NF model: n bits** where NexusForever's current model declares a different width for this field. |

Unions with structure cases are followed by a case table (value → structure). Messages with nested
structure also get a collapsible pseudocode summary that reads like the client's parser, for example:

```
Guid = read_bits(32)
Type = read_bits(6)
switch Type:  # EntityModel
    case 0, 8, 10, 11, 13, 32: read_EntityModel_1()
...
repeat StatsCount times:  # Stats[]
    Stat = read_bits(5)
```

All counts, discriminants and conditions refer to fields **earlier in the same structure** (or an
enclosing one). The client never reads ahead.

## Confidence levels

| Level | Message directions | Meaning |
|---|---|---|
| oracle-verified | {{C_ORACLE}} | Emulator-verified **and** Bezgelor's real encoder for the message produces bytes the client's parser accepts with no bits left over and rejects when truncated (Bezgelor's `client_oracle` test suite runs the client's own unpack function on encoded packets). |
| emulator-verified | {{C_EMU}} | Extracted from the decompiled serializer and replayed through the client's own reader/writer under emulation. Every union case and both sides of every condition were exercised. |
| hand-documented | {{C_MANUAL}} | Wrapper messages whose serializer is not a field list (byte-aligned blobs). Written by hand from the decompiled code, matching NexusForever/Bezgelor behaviour. |
| decompile-derived | {{C_DERIVED}} | Extracted but not verified. |
| not parsed | {{C_UNPARSED}} | The generator could not interpret the serializer; no layout is given. |
| NF-only | {{N_NFONLY}} | Opcodes NexusForever defines that this client build does not register (listed in the index only). |

"Verified" is about **wire shape**: order, widths, which field drives which array, case or condition,
and (for the reader) where each field lands in the client's structure. It does not verify names or
meanings, value ranges, or whether a server ever sends a given case.

### Verification

For a server→client message, the client's unpack function runs under emulation with its bit-reader
primitives hooked. The layout is turned into a plan: the exact sequence of reads it predicts, with
array counts set to 2, each union case selected in turn, and each optional block both present and
absent. Each hooked read must match the next planned read (same primitive, same width) and is answered
with the planned value. A layout passes when the client consumes the whole plan and returns success,
for every variant. A second pass fills every plain field with a distinct value. If the client branched
on a field the layout treats as plain, its read sequence would diverge. The decoded structure is also
compared with the served values to check field offsets.

For a client→server message, a source structure is built in emulator memory from the layout, the
client's pack function runs with its writer forced onto the slow path, and every write (width and
value) is recorded and compared with the prediction.

As an independent check of the extractor, the {{X_CHECKED}} server→client messages whose reader is
a flat list of reads were also extracted with a plain text match on the decompiled code. All
{{X_AGREE}} agree field for field with the generated layouts.

The verifier was itself checked by mutating correct layouts (one width off by one, two offsets
swapped, a field's width changed): each mutation was detected.

What emulation assumes: the semantics of the client's few bit-stream primitives (read/write *N* bits,
string, raw bytes). Those are documented above and confirmed end to end by Bezgelor's oracle tests,
which feed real encoded bytes to the unmodified client parser.

## Coverage

Counted honestly, per (de)serializer function:

- **{{F_TOTAL}} distinct functions** analysed (message readers/writers plus every nested-structure
  function they call): **{{F_FULL}} parsed completely**, {{F_PARTIAL}} partially, {{F_FAILED}} failed,
  {{F_MANUAL}} documented by hand instead.
- **{{N_DIRS}} message directions** ({{N_MSGS}} messages): {{C_ORACLE}} oracle-verified,
  {{C_EMU}} emulator-verified, {{C_MANUAL}} hand-documented, {{C_DERIVED}} decompile-derived only,
  {{C_UNPARSED}} not parsed. Verification took {{RUNS}} emulated runs in total.
- The {{C_UNPARSED}} unparsed ids (0x30101 and 0x30201, registered with flag 3 and ids above 0xFFFF)
  use a different, non-bit-packed reader that the generator does not interpret. They are listed but
  not described.
- **NexusForever join:** {{V_TOTAL}} message directions have a NexusForever model with a matching
  method. {{V_MATCH}} line up exactly, {{V_WIDTH}} differ only in field widths, {{V_STRUCT}} are
  shaped differently, and {{V_UNPARSED}} use constructs the generator could not read in the NexusForever source
  (no comparison is made for those).
- {{N_STRUCTS_S2C}} server→client and {{N_STRUCTS_C2S}} client→server nested structures.

## Where the client's layouts differ from NexusForever's models (highlights)

Offered back in case they are useful. The comparison is with NexusForever's code on {{DATE}}. Their models
keep changing, and some of these differences may be gone, so please check their code before you use the list.
Some examples:

{{NF_HIGHLIGHTS}}

The full list, with side-by-side wire sequences for structural differences, is in
[layout-notes.md](layout-notes.md).

### Contributing back

These findings are offered to the NexusForever community. Anyone is welcome to take them upstream. We
have not opened any issues or pull requests ourselves.

## Families

| Family | Messages |
|---|---|
{{FAMILY_TABLE}}

Families follow NexusForever's model folders where a model exists and name keywords otherwise.
Unnamed ids are grouped under *Unidentified*.

## Regenerating

The generator lives in [`tools/community/protocol/`](../../../tools/community/protocol/) in the Bezgelor
repository. It needs a local reverse-engineering workspace (a Ghidra project of the retail client and
its message table), the retail client binary (for emulation), and NexusForever and Bezgelor checkouts.
None of these are redistributed. Paths are configured by environment variables. See the generator's
own README.

## Credits

- The [NexusForever](https://github.com/NexusForever/NexusForever) team and contributors, whose message
  models, names and years of protocol work this reference builds on. Thank you.
- Bezgelor contributors.
- Everyone who has kept WildStar alive since the servers went dark.

Corrections are welcome. A difference you can show with a capture or a client test is especially
valuable.

import std/[unittest, importUtils], necsuspd/hebitmap, necsuspd/stubs/graphics, vmath

suite "bswap32":
  test "reverses byte order":
    check bswap32(0x12345678'u32) == 0x78563412'u32

  test "identity for zero":
    check bswap32(0x00000000'u32) == 0x00000000'u32

  test "identity for all ones":
    check bswap32(0xFFFFFFFF'u32) == 0xFFFFFFFF'u32

  test "single byte values":
    check bswap32(0xFF000000'u32) == 0x000000FF'u32
    check bswap32(0x000000FF'u32) == 0xFF000000'u32

suite "getBounds":
  test "full bounds when all pixels opaque (8x4, rowbytes=1)":
    var mask: seq[uint8] = @[0xFF'u8, 0xFF, 0xFF, 0xFF]
    let b = getBounds(mask, 1, 8, 4)
    check b == (ivec2(0, 0), ivec2(8, 4))

  test "empty mask returns zeros":
    var mask: seq[uint8] = @[0x00'u8, 0x00, 0x00, 0x00]
    let b = getBounds(mask, 1, 8, 4)
    check b == (ivec2(0, 0), ivec2(0, 0))

  test "single pixel at column 3, row 2 (8x4)":
    # rowbytes=1; pixel x=3 in row y=2 → byte[2], bit 7-3=4 → 0x10
    var mask = @[0x00'u8, 0x00, 0x10'u8, 0x00]
    let b = getBounds(mask, 1, 8, 4)
    check b == (ivec2(3, 2), ivec2(1, 1))

  test "partial rows trimmed (32x4, rowbytes=4)":
    # 32 wide image; only columns 8-15 in rows 1-2 are opaque
    var mask = newSeq[uint8](4 * 4)
    # row 1: byte index 1 (columns 8-15) = 0xFF
    mask[1 * 4 + 1] = 0xFF
    # row 2: byte index 1 (columns 8-15) = 0xFF
    mask[2 * 4 + 1] = 0xFF
    let b = getBounds(mask, 4, 32, 4)
    check b == (ivec2(8, 1), ivec2(8, 2))

suite "bufferAlign8_32":
  test "aligned copy: 8 pixels, all white":
    var src: seq[uint8] = @[0xFF'u8]
    var dst = newSeq[uint8](4)
    bufferAlign8_32(dst, 4, src, 1, ivec2(0, 0), ivec2(8, 1))
    check dst[0] == 0xFF
    check dst[1] == 0x00
    check dst[2] == 0x00
    check dst[3] == 0x00

  test "aligned copy: 8 pixels, alternating":
    var src: seq[uint8] = @[0xAA'u8]
    var dst = newSeq[uint8](4)
    bufferAlign8_32(dst, 4, src, 1, ivec2(0, 0), ivec2(8, 1))
    check dst[0] == 0xAA

  test "copies from offset column (x=3, w=5 from 8-wide src)":
    # src byte = 0b00011111 = 0x1F (bits 4-0 set, columns 3-7 white)
    var src: seq[uint8] = @[0x1F'u8]
    var dst = newSeq[uint8](4)
    bufferAlign8_32(dst, 4, src, 1, ivec2(3, 0), ivec2(5, 1))
    # dst bits 0-4 should be the 5 white pixels from src[3..7]
    # src col 3: bit 4 of 0x1F = 1 → dst bit 7 of byte 0
    # src col 4: bit 3 of 0x1F = 1 → dst bit 6 of byte 0
    # src col 5: bit 2 of 0x1F = 1 → dst bit 5 of byte 0
    # src col 6: bit 1 of 0x1F = 1 → dst bit 4 of byte 0
    # src col 7: bit 0 of 0x1F = 1 → dst bit 3 of byte 0
    check (dst[0] and 0xF8'u8) == 0xF8

  test "padding columns are zero":
    var src: seq[uint8] = @[0xFF'u8]
    var dst = newSeq[uint8](4)
    bufferAlign8_32(dst, 4, src, 1, ivec2(0, 0), ivec2(4, 1))
    # only 4 pixels copied, next 4 bits should be zero
    check dst[0] == 0xF0

  test "shifted copy spanning multiple bytes (origin.x not byte-aligned)":
    # 16-wide, 1-row src; columns 3..15 (13 px) copied with a 3-bit shift.
    var src: seq[uint8] = @[0xB4'u8, 0xC8'u8]
    var dst = newSeq[uint8](4)
    bufferAlign8_32(dst, 4, src, 2, ivec2(3, 0), ivec2(13, 1))
    check dst[0] == 0xA6
    check dst[1] == 0x40
    check dst[2] == 0x00
    check dst[3] == 0x00

  test "shifted copy touching the exact right edge of a tightly-packed row":
    # bounds extend all the way to the last bit of src (no rowbyte padding
    # beyond width) with a non-byte-aligned origin, exercising the one-byte
    # lookahead past the end of the source row.
    var src: seq[uint8] = @[0xB4'u8, 0xC8'u8]
    var dst = newSeq[uint8](4)
    bufferAlign8_32(dst, 4, src, 2, ivec2(9, 0), ivec2(7, 1))
    # bytes are 10110100 11001000; columns 9..15 = 1,0,0,1,0,0,0
    check dst[0] == 0b10010000'u8
    check dst[1] == 0x00

suite "fromLCDBitmap":
  privateAccess(HEBitmap)
  test "all-white opaque 8x4 bitmap":
    let img = newImage("test", 8, 4, kColorWhite)
    let bmp = fromLCDBitmap(img)
    check bmp.size.x == 8
    check bmp.size.y == 4
    check bmp.boundsCoords.x == 0
    check bmp.boundsCoords.y == 0
    check bmp.boundsSize.x == 8
    check bmp.boundsSize.y == 4
    check bmp.rowbytes == 4
    # all white pixels → data bits all 1
    check bmp.data[0] == 0xFF
    check bmp.mask.len == 0

  test "all-black opaque 8x4 bitmap":
    let img = newImage("test", 8, 4, kColorBlack)
    let bmp = fromLCDBitmap(img)
    check bmp.data[0] == 0x00

  test "masked bitmap: single opaque pixel at (2,1) in 8x4":
    let img = newImage("img", 8, 4, kColorWhite)
    let mask = newImage("mask", 8, 4, kColorBlack)
    # kColorBlack in stubs = true = transparent → bit 0 in packed mask
    # To make pixel (2,1) opaque: set it to kColorWhite in mask
    # Wait: stub mask: true=transparent, false=opaque (kColorWhite)
    # newImage with kColorBlack → all true → all transparent
    # Set (2,1) to kColorWhite to make it opaque
    mask.set(2, 1, kColorWhite)
    img.setBitmapMask(mask)
    let bmp = fromLCDBitmap(img)
    check bmp.boundsCoords.x == 2
    check bmp.boundsCoords.y == 1
    check bmp.boundsSize.x == 1
    check bmp.boundsSize.y == 1
    check bmp.rowbytes == 4
    check bmp.mask.len == 4
    # The single opaque pixel → mask bit 0 of word = bit 7 of first byte = 0x80
    check bmp.mask[0] == 0x80
    # Source image is all white → data bit = 1
    check bmp.data[0] == 0x80

  test "rowbytes is always multiple of 4":
    for w in [1, 8, 16, 17, 32, 33]:
      let img = newImage("t", w, 1, kColorWhite)
      let bmp = fromLCDBitmap(img)
      check bmp.rowbytes == ((w + 31) div 32) * 4

suite "draw":
  setup:
    resetFrameBuffer()

  test "draws 8 white pixels at (0,0)":
    let img = newImage("t", 8, 1, kColorWhite)
    let bmp = fromLCDBitmap(img)
    bmp.draw(ivec2(0, 0))
    let row = framebufferRow(0)
    check row[0 ..< 8] == "........"
    check row[8] == 'X'

  test "draws 8 white pixels at (4,0)":
    let img = newImage("t", 8, 1, kColorWhite)
    let bmp = fromLCDBitmap(img)
    bmp.draw(ivec2(4, 0))
    let row = framebufferRow(0)
    check row[0 ..< 4] == "XXXX"
    check row[4 ..< 12] == "........"
    check row[12] == 'X'

  test "draws 8 black pixels at (0,0) - black overwrites black (no change)":
    let img = newImage("t", 8, 1, kColorBlack)
    let bmp = fromLCDBitmap(img)
    bmp.draw(ivec2(0, 0))
    let row = framebufferRow(0)
    check row[0 ..< 8] == "XXXXXXXX"

  test "draws at correct row":
    let img = newImage("t", 8, 1, kColorWhite)
    let bmp = fromLCDBitmap(img)
    bmp.draw(ivec2(0, 3))
    check framebufferRow(0)[0] == 'X'
    check framebufferRow(3)[0 ..< 8] == "........"

  test "clips when drawn partially off left edge":
    let img = newImage("t", 8, 1, kColorWhite)
    let bmp = fromLCDBitmap(img)
    bmp.draw(ivec2(-4, 0))
    let row = framebufferRow(0)
    check row[0 ..< 4] == "...."
    check row[4] == 'X'

  test "does not draw when fully off screen":
    let img = newImage("t", 8, 1, kColorWhite)
    let bmp = fromLCDBitmap(img)
    bmp.draw(ivec2(-8, 0))
    check framebufferRow(0)[0] == 'X'

  test "masked draw: only opaque pixels reach framebuffer":
    let img = newImage("img", 8, 1, kColorWhite)
    let mask = newImage("mask", 8, 1, kColorBlack)
    # Make pixels 0-3 opaque (kColorWhite = opaque in stubs)
    for x in 0 ..< 4:
      mask.set(x, 0, kColorWhite)
    img.setBitmapMask(mask)
    let bmp = fromLCDBitmap(img)
    bmp.draw(ivec2(0, 0))
    let row = framebufferRow(0)
    check row[0 ..< 4] == "...."
    check row[4 ..< 8] == "XXXX"

  test "draws 32-pixel wide white bitmap at x=0":
    let img = newImage("t", 32, 1, kColorWhite)
    let bmp = fromLCDBitmap(img)
    bmp.draw(ivec2(0, 0))
    let row = framebufferRow(0)
    check row[0 ..< 32] == "................................"
    check row[32] == 'X'

  test "draws 32-pixel wide white bitmap at x=16":
    let img = newImage("t", 32, 1, kColorWhite)
    let bmp = fromLCDBitmap(img)
    bmp.draw(ivec2(16, 0))
    let row = framebufferRow(0)
    check row[0 ..< 16] == "XXXXXXXXXXXXXXXX"
    check row[16 ..< 48] == "................................"
    check row[48] == 'X'

suite "draw inverted":
  setup:
    resetFrameBuffer()

  test "inverts an opaque black bitmap to white":
    let img = newImage("t", 8, 1, kColorBlack)
    let bmp = fromLCDBitmap(img)
    bmp.draw(ivec2(0, 0), inverted = true)
    check framebufferRow(0)[0 ..< 8] == "........"

  test "inverts an opaque white bitmap to black":
    # Seed the row white so the inverted (black) result is observable.
    fromLCDBitmap(newImage("w", 8, 1, kColorWhite)).draw(ivec2(0, 0))
    check framebufferRow(0)[0 ..< 8] == "........"
    let bmp = fromLCDBitmap(newImage("t", 8, 1, kColorWhite))
    bmp.draw(ivec2(0, 0), inverted = true)
    check framebufferRow(0)[0 ..< 8] == "XXXXXXXX"

  test "inverted masked draw only touches opaque pixels":
    let img = newImage("img", 8, 1, kColorBlack)
    let mask = newImage("mask", 8, 1, kColorBlack)
    for x in 0 ..< 4:
      mask.set(x, 0, kColorWhite)
    img.setBitmapMask(mask)
    let bmp = fromLCDBitmap(img)
    bmp.draw(ivec2(0, 0), inverted = true)
    let row = framebufferRow(0)
    # opaque black pixels 0-3 invert to white; 4-7 stay untouched (black)
    check row[0 ..< 4] == "...."
    check row[4 ..< 8] == "XXXX"

  test "inverted shifted (right-shift path) at unaligned x":
    let bmp = fromLCDBitmap(newImage("t", 8, 1, kColorBlack))
    bmp.draw(ivec2(4, 0), inverted = true)
    let row = framebufferRow(0)
    check row[0 ..< 4] == "XXXX"
    check row[4 ..< 12] == "........"

  test "inverted clipped off left edge (left-shift path)":
    let bmp = fromLCDBitmap(newImage("t", 8, 1, kColorBlack))
    bmp.draw(ivec2(-4, 0), inverted = true)
    let row = framebufferRow(0)
    check row[0 ..< 4] == "...."
    check row[4] == 'X'

  test "inverted=false is unchanged (opaque white stays white)":
    let bmp = fromLCDBitmap(newImage("t", 8, 1, kColorWhite))
    bmp.draw(ivec2(0, 0), inverted = false)
    check framebufferRow(0)[0 ..< 8] == "........"

suite "draw flipped":
  setup:
    resetFrameBuffer()

  proc trimmedBitmap(): HEBitmap =
    ## 8x6 white bitmap whose opaque rows (1 and 2) leave a 1px top margin and a
    ## 3px bottom margin. Row 1 is fully opaque; row 2 only pixels 0-3.
    let img = newImage("img", 8, 6, kColorWhite)
    let mask = newImage("mask", 8, 6, kColorBlack)
    for x in 0 ..< 8:
      mask.set(x, 1, kColorWhite)
    for x in 0 ..< 4:
      mask.set(x, 2, kColorWhite)
    img.setBitmapMask(mask)
    fromLCDBitmap(img)

  test "mirrors trimmed margins within the full bitmap height":
    trimmedBitmap().draw(ivec2(0, 0), flipY = true)
    # Source row r lands on row 5 - r
    check framebufferRow(0)[0 ..< 8] == "XXXXXXXX"
    check framebufferRow(1)[0 ..< 8] == "XXXXXXXX"
    check framebufferRow(2)[0 ..< 8] == "XXXXXXXX"
    check framebufferRow(3)[0 ..< 8] == "....XXXX"
    check framebufferRow(4)[0 ..< 8] == "........"
    check framebufferRow(5)[0 ..< 8] == "XXXXXXXX"

  test "clips flipped rows off the top edge":
    trimmedBitmap().draw(ivec2(0, -4), flipY = true)
    # Source row 2 lands on row -1 (clipped); source row 1 on row 0
    check framebufferRow(0)[0 ..< 8] == "........"
    check framebufferRow(1)[0 ..< 8] == "XXXXXXXX"

  test "clips flipped rows off the bottom edge":
    trimmedBitmap().draw(ivec2(0, LCD_ROWS - 4), flipY = true)
    # Source row 2 lands on the last row; source row 1 is clipped
    check framebufferRow(LCD_ROWS - 2)[0 ..< 8] == "XXXXXXXX"
    check framebufferRow(LCD_ROWS - 1)[0 ..< 8] == "....XXXX"

suite "toBytes/fromBytes":
  privateAccess(HEBitmap)

  test "round-trips an opaque bitmap":
    let img = newImage("test", 8, 4, kColorWhite)
    let original = fromLCDBitmap(img)
    let restored = fromBytes(original.toBytes())
    check restored.size == original.size
    check restored.boundsCoords == original.boundsCoords
    check restored.boundsSize == original.boundsSize
    check restored.rowbytes == original.rowbytes
    check restored.data == original.data
    check restored.mask == original.mask

  test "round-trips a masked bitmap":
    let img = newImage("img", 8, 4, kColorWhite)
    let mask = newImage("mask", 8, 4, kColorBlack)
    mask.set(2, 1, kColorWhite)
    img.setBitmapMask(mask)
    let original = fromLCDBitmap(img)
    let restored = fromBytes(original.toBytes())
    check restored.size == original.size
    check restored.boundsCoords == original.boundsCoords
    check restored.boundsSize == original.boundsSize
    check restored.rowbytes == original.rowbytes
    check restored.data == original.data
    check restored.mask == original.mask

  test "fromBytes raises ValueError on invalid magic":
    var bytes = newSeq[byte](40)
    expect ValueError:
      discard fromBytes(bytes)

  test "fromBytes raises ValueError on empty buffer":
    expect ValueError:
      discard fromBytes(newSeq[byte](0))

suite "toBytes/seqFromBytes":
  privateAccess(HEBitmap)

  test "round-trips an empty seq":
    let original = new(seq[HEBitmap])
    original[] = @[]
    let restored = seqFromBytes(original.toBytes())
    check restored[].len == 0

  test "round-trips a seq of opaque bitmaps":
    let original = new(seq[HEBitmap])
    original[] = @[
      fromLCDBitmap(newImage("a", 8, 4, kColorWhite)),
      fromLCDBitmap(newImage("b", 16, 2, kColorBlack)),
    ]
    let restored = seqFromBytes(original.toBytes())
    check restored[].len == 2
    for i in 0 ..< 2:
      check restored[i].size == original[i].size
      check restored[i].boundsCoords == original[i].boundsCoords
      check restored[i].boundsSize == original[i].boundsSize
      check restored[i].rowbytes == original[i].rowbytes
      check restored[i].data == original[i].data
      check restored[i].mask == original[i].mask

  test "round-trips a seq containing a masked bitmap":
    let img = newImage("img", 8, 4, kColorWhite)
    let mask = newImage("mask", 8, 4, kColorBlack)
    mask.set(2, 1, kColorWhite)
    img.setBitmapMask(mask)
    let original = new(seq[HEBitmap])
    original[] = @[fromLCDBitmap(img)]
    let restored = seqFromBytes(original.toBytes())
    check restored[0].mask == original[0].mask

  test "seqFromBytes raises ValueError on invalid magic":
    expect ValueError:
      discard seqFromBytes(newSeq[byte](8))

  test "seqFromBytes raises ValueError on empty buffer":
    expect ValueError:
      discard seqFromBytes(newSeq[byte](0))

suite "copy":
  privateAccess(HEBitmapObj)

  proc isSet(bytes: seq[uint8], rowbytes, x, y: int32): bool =
    (bytes[y * rowbytes + x div 8] and (0x80'u8 shr (x mod 8))) != 0

  proc build(width, height: int32, inMask: proc(x, y: int32): bool): HEBitmap =
    ## Every third pixel is white
    let rowbytes = (width + 7) div 8
    var data, mask = newSeq[uint8](rowbytes * height)
    for y in 0'i32 ..< height:
      for x in 0'i32 ..< width:
        let bit = 0x80'u8 shr (x mod 8)
        if (x + y) mod 3 == 0:
          data[y * rowbytes + x div 8] = data[y * rowbytes + x div 8] or bit
        if inMask != nil and inMask(x, y):
          mask[y * rowbytes + x div 8] = mask[y * rowbytes + x div 8] or bit
    newHEBitmap(width, height, data, rowbytes, mask, rowbytes, inMask != nil)

  proc verify(width, height, padding: int32, inMask: proc(x, y: int32): bool) =
    let padded = build(width, height, inMask).copy(padding)
    check padded.size == ivec2(width + padding * 2, height + padding * 2)
    check padded.boundsSize == padded.size
    var mismatches = 0
    for y in 0'i32 ..< padded.size.y:
      for x in 0'i32 ..< padded.rowbytes * 8:
        let srcX = x - padding
        let srcY = y - padding
        let opaque =
          srcX in 0'i32 ..< width and srcY in 0'i32 ..< height and
          (inMask == nil or inMask(srcX, srcY))
        if padded.mask.isSet(padded.rowbytes, x, y) != opaque:
          mismatches += 1
        if padded.data.isSet(padded.rowbytes, x, y) !=
            (opaque and (srcX + srcY) mod 3 == 0):
          mismatches += 1
    check mismatches == 0

  test "keeps every pixel in place":
    # The mask leaves uneven margins, so that the bounds get trimmed
    for width in [20'i32, 32, 45, 64, 70]:
      for padding in [0'i32, 1, 13, 32, 40]:
        verify(width, 24, padding) do(x, y: int32) -> bool:
          x in 5'i32 ..< width - 2 and y in 3'i32 ..< 20 and (x * y) mod 5 != 0

  test "gives an opaque bitmap a mask":
    for width in [20'i32, 32, 45, 64, 70]:
      for padding in [0'i32, 1, 13, 32, 40]:
        verify(width, 10, padding, nil)

  test "defaults to no padding, and shares nothing with the source":
    let source = build(20, 10, nil)
    let copied = source.copy()
    check copied.size == source.size
    check copied.data == source.data
    copied.data[0] = not copied.data[0]
    check copied.data != source.data

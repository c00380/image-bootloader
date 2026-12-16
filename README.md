# image-bootloader

An assembly program that displays a single picture from a legacy BIOS bootloader. It also includes a Python program that converts any image you like into a binary the program can load.

## Files

| File | Description |
| --- | --- |
| `boot.asm` | The bootloader |
| `img2bin.py` | Program that converts an image to binary |
| `boot.img` | A precompiled sample bootloader |

## Usage

1. Convert an image to binary.

   ```
   python img2bin.py image.png
   python img2bin.py image.png image.bin --mode 1024x768x16 --fill
   ```

2. Assemble the bootloader.

   ```
   nasm -f bin boot.asm -o boot.bin
   copy /b boot.bin + image.bin boot.img
   ```

3. Write `boot.img` to a disk, or boot it with QEMU.

   ```
   qemu-system-i386 -drive format=raw,file=boot.img
   ```

## Conversion options (`img2bin.py`)

```
python img2bin.py picture [image.bin] [--mode WxHxB] [--fill] [--nodither]
```

| Option | Description |
| --- | --- |
| `--mode WxHxB` | Resolution and color depth. Default is `800x600x16` |
| `--fill` | Crop the center so the image fills the screen (by default the whole image is fitted, with black bars added) |
| `--nodither` | Disable error-diffusion dithering |

### Available modes

| Specifier | VBE mode | Colors |
| --- | --- | --- |
| `640x480x8` | 0x101 | 256 colors |
| `800x600x8` | 0x103 | 256 colors |
| `1024x768x8` | 0x105 | 256 colors |
| `1280x1024x8` | 0x107 | 256 colors |
| `640x480x16` | 0x111 | 65,536 colors (5:6:5) |
| `800x600x16` | 0x114 | 65,536 colors |
| `1024x768x16` | 0x117 | 65,536 colors |
| `1280x1024x16` | 0x11A | 65,536 colors |

- For 8-bit modes, a 256-color palette is built with median cut, and error is diffused with Floyd-Steinberg.
- For 16-bit modes, the image is converted to 5:6:5 with Floyd-Steinberg error diffusion applied during conversion.
- When downscaling, an unsharp mask is used to restore a little of the edge sharpness.

## How it works

1. Shows a blue screen with `Please be patient...` and a progress bar.
2. Copies the whole image to extended memory (above 1 MB). It opens the A20 gate and uses a 4 GB segment limit in unreal mode.
3. Sets the mode via VBE (for 8-bit modes, uses the 8-bit DAC if available, and sets the palette), then copies from extended memory to VRAM through the 64 KB bank-switching window.
4. If extended memory is unavailable (A20 won't open, no memory above 1 MB, or insufficient capacity), it streams directly from disk to VRAM. On failure it retries up to 4 times.

## Disk layout (512 bytes/sector)

```
LBA 0        Boot sector (stage 1)
LBA 1..6     Stage 2 (loader + viewer)
LBA 7..9     Image header (3 sectors)
LBA 10..     Pixel data (rows stored consecutively, no padding at row ends)
```

### Image header

| Offset | Content |
| --- | --- |
| 0 | `IMG1` |
| 4 | word: VBE mode number |
| 6 | word: width |
| 8 | word: height |
| 10 | byte: bits per pixel (8 or 16) |
| 12 | dword: number of data sectors |
| 256 | Palette, 768 bytes (R, G, B, each 0–255; used only in 8-bit mode) |

## Notes

- A BIOS with VBE 1.2 or later is required.

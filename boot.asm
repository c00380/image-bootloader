; boot.asm - boot-sector image viewer (16-bit real mode, VESA BIOS)
;
; Shows one picture made by img2bin.py, up to 1280x1024. Needs a VESA BIOS (VBE 1.2+) that has the
; chosen mode. A blue loading screen with a progress bar is shown while the whole
; picture is copied into extended memory (unreal mode); then it is copied into video memory
; through the banked 64KB window. Without usable extended memory (A20/size),
; it streams the disk straight into video memory (no loading screen).
;
; Disk layout (512 byte sectors)
;   LBA 0         boot sector (stage 1)
;   LBA 1..6      stage 2 (loader + viewer)
;   LBA 7..9      image header (3 sectors)
;   LBA 10..      pixel data, row after row, no padding between rows
;
; Image header
;   0    'IMG1'
;   4    word  VBE mode number (0x101 640x480x8, 0x103 800x600x8,
;              0x105 1024x768x8, 0x107 1280x1024x8,
;              0x111 640x480x16 (5:6:5), 0x114 800x600x16,
;              0x117 1024x768x16, 0x11A 1280x1024x16)
;   6    word  width
;   8    word  height
;   10   byte  bits per pixel (8 or 16)
;   12   dword data sectors
;   256  768 bytes palette (R,G,B 0..255) for 8 bits per pixel
;
; Build: nasm -f bin boot.asm -o boot.bin

[bits 16]
[org 0x7C00]

STAGE2_SECTORS equ 6
HDR_LBA        equ 1 + STAGE2_SECTORS
DATA_LBA       equ HDR_LBA + 3
HDR            equ 0x9000           ; 3 sectors
MI             equ 0x9800           ; VBE mode info (256 bytes)
BUF_SEG        equ 0x1000           ; 32KB disk buffer
LBA_CHUNK      equ 25               ; sectors per INT 13h call (EDD safe)
EXT_BASE       equ 0x100000         ; the image is copied here first
TITLE_OFS      equ (11 * 80 + 35) * 2
BAR_OFS        equ (13 * 80 + 20) * 2
BAR_LEN        equ 40

; =====================  stage 1: boot sector  =====================
start:
    cli
    xor  ax, ax
    mov  ds, ax
    mov  es, ax
    mov  ss, ax
    mov  sp, 0x7C00
    sti
    cld
    mov  [drive], dl

    cmp  dl, 0x80
    jb   .chs                       ; floppy: CHS
    mov  ah, 0x41                   ; LBA extensions present?
    mov  bx, 0x55AA
    int  0x13
    jc   .chs
    cmp  bx, 0xAA55
    jne  .chs
    test cl, 1
    jz   .chs
    mov  byte [use_lba], 1
    jmp  .geom_done
.chs:
    mov  ah, 0x08
    mov  dl, [drive]
    xor  di, di
    int  0x13
    jc   disk_error
    mov  al, cl
    and  ax, 0x3F
    mov  [spt], ax
    movzx ax, dh
    inc  ax
    mov  [heads], ax
.geom_done:
    xor  ax, ax
    mov  es, ax

    mov  eax, 1
    mov  cx, STAGE2_SECTORS
    mov  bx, 0x7E00
    call read
    jmp  stage2

; read: eax = start LBA, cx = sector count, es:bx = destination (conventional
; memory, must not cross a 64KB boundary). Retries, then shows the error.
read:
    mov  [r_lba], eax
    mov  [r_cnt], cx
    mov  [r_off], bx
    mov  byte [tries], 4
.next:
    mov  cx, [r_cnt]
    or   cx, cx
    jz   .ret
    cmp  byte [use_lba], 0
    je   .chs
    cmp  cx, LBA_CHUNK
    jbe  .n1
    mov  cx, LBA_CHUNK
.n1:
    mov  [n], cx
    mov  [dap_cnt], cx
    mov  ax, [r_off]
    mov  [dap_off], ax
    mov  [dap_seg], es
    mov  eax, [r_lba]
    mov  [dap_lba], eax
    mov  si, dap
    mov  ah, 0x42
    mov  dl, [drive]
    jmp  .do
.chs:
    mov  eax, [r_lba]
    xor  edx, edx
    movzx ecx, word [spt]
    div  ecx                        ; eax = track, edx = sector index
    mov  cx, [spt]
    sub  cx, dx                     ; sectors left on this track
    cmp  cx, [r_cnt]
    jbe  .n2
    mov  cx, [r_cnt]
.n2:
    mov  [n], cx
    inc  dl
    mov  [sec], dl
    xor  edx, edx
    movzx ecx, word [heads]
    div  ecx                        ; eax = cylinder, edx = head
    mov  ch, al
    mov  cl, ah
    shl  cl, 6
    or   cl, [sec]
    mov  dh, dl
    mov  dl, [drive]
    mov  al, [n]
    mov  bx, [r_off]
    mov  ah, 0x02
.do:
    int  0x13
    jnc  .ok
    dec  byte [tries]
    jz   disk_error
    xor  ax, ax                     ; reset controller, retry
    mov  dl, [drive]
    int  0x13
    jmp  .next
.ok:
    mov  byte [tries], 4
    movzx ecx, word [n]
    sub  [r_cnt], cx
    add  [r_lba], ecx
    shl  cx, 9
    add  [r_off], cx
    jmp  .next
.ret:
    ret

disk_error:
no_mode:
bad_mode:
bad_data:
fatal:
    mov  ax, 0x0003
    int  0x10
    mov  si, msg_err
    call prints
hang:
    hlt
    jmp  hang
prints:                             ; si = 0-terminated string
    lodsb
    or   al, al
    jz   .r
    call tty
    jmp  prints
.r: ret

tty:
    mov  ah, 0x0E
    xor  bx, bx
    int  0x10
    ret

msg_err:   db 'Wait, what happened?', 0

drive:   db 0
use_lba: db 0
tries:   db 0
sec:     db 0
spt:     dw 0
heads:   dw 0
n:       dw 0
r_cnt:   dw 0
r_off:   dw 0
r_lba:   dd 0

dap:
    db 0x10, 0
dap_cnt: dw 0
dap_off: dw 0
dap_seg: dw 0
dap_lba: dd 0, 0

times 510 - ($ - $$) db 0
dw 0xAA55


; =====================  stage 2: loader + viewer  =====================
stage2:
    mov  ax, 0x0003
    int  0x10
    mov  ah, 0x01                   ; hide the cursor
    mov  cx, 0x2000
    int  0x10
    mov  ax, 0xB800
    mov  es, ax
    xor  di, di
    mov  ax, 0x1F20
    mov  cx, 80 * 25
    rep  stosw
    mov  di, TITLE_OFS
    mov  si, msg_loading
    mov  ah, 0x1F
.t: lodsb
    or   al, al
    jz   .tdone
    stosw
    jmp  .t
.tdone:
    mov  di, BAR_OFS
    mov  ax, 0x19B0
    mov  cx, BAR_LEN
    rep  stosw
    xor  ax, ax
    mov  es, ax

    mov  eax, HDR_LBA
    mov  cx, 3
    mov  bx, HDR
    call read
    cmp  dword [HDR], 'IMG1'
    jne  bad_data

    mov  ax, [HDR + 4]
    mov  [vmode], ax
    mov  ax, 0x4F01
    mov  cx, [vmode]
    mov  di, MI
    int  0x10
    cmp  ax, 0x004F
    jne  no_mode
    test byte [MI], 1               ; mode supported by this hardware?
    jz   no_mode
    movzx ax, byte [HDR + 10]
    shr  ax, 3
    mul  word [HDR + 6]             ; bytes per row
    cmp  ax, [MI + 16]              ; the rows must follow each other
    jne  bad_mode
    mov  ax, [HDR + 6]
    cmp  ax, [MI + 18]
    jne  bad_mode
    mov  ax, [HDR + 8]
    cmp  ax, [MI + 20]
    jne  bad_mode
    cmp  word [MI + 6], 64          ; 64KB window
    jne  bad_mode
    mov  ax, [MI + 4]               ; granularity in KB
    or   ax, ax
    jz   bad_mode
    mov  cx, ax
    mov  ax, 64
    xor  dx, dx
    div  cx
    mov  [step], ax                 ; granules per 64KB window
    mov  al, [MI + 2]               ; window A: relocatable + writable?
    and  al, 5
    cmp  al, 5
    jne  .tryb
    mov  byte [win], 0
    mov  ax, [MI + 8]
    jmp  .gotw
.tryb:
    mov  al, [MI + 3]
    and  al, 5
    cmp  al, 5
    jne  bad_mode
    mov  byte [win], 1
    mov  ax, [MI + 10]
.gotw:
    mov  [winseg], ax

    ; ---- extended memory available?  If not, stream straight to the screen ----
    mov  eax, [HDR + 12]
    mov  [lsec], eax                ; image sectors
    mov  byte [useext], 0
    call ext_check
    jc   .direct
    mov  byte [useext], 1

    ; ---- copy the whole image into extended memory ----
    mov  dword [lba], DATA_LBA
    mov  eax, [lsec]
    mov  [remain], eax
    mov  dword [xptr], EXT_BASE
    mov  dword [done], 0
.load:
    mov  eax, [remain]
    test eax, eax
    jz   .loaded
    cmp  eax, 64
    jbe  .n64
    mov  eax, 64
.n64:
    mov  [nsec], ax
    mov  cx, ax
    mov  eax, [lba]
    xor  bx, bx
    mov  dx, BUF_SEG
    mov  es, dx
    call read
    xor  ax, ax
    mov  es, ax
    mov  eax, [r_lba]
    mov  [lba], eax
    call unreal                     ; (a BIOS call may reset segment limits)
    mov  esi, BUF_SEG << 4
    mov  edi, [xptr]
    movzx ecx, word [nsec]
    shl  ecx, 7
    a32 rep movsd
    movzx eax, word [nsec]
    sub  [remain], eax
    add  [done], eax
    shl  eax, 9
    add  [xptr], eax

    mov  eax, [done]
    mov  ecx, BAR_LEN
    mul  ecx
    div  dword [lsec]
    mov  cx, ax
    mov  ax, 0xB800
    mov  es, ax
    mov  di, BAR_OFS
    mov  ax, 0x1FDB
    rep  stosw
    xor  ax, ax
    mov  es, ax
    jmp  .load
.loaded:

.direct:
    mov  ax, 0x4F02
    mov  bx, [vmode]
    int  0x10
    cmp  ax, 0x004F
    jne  no_mode

    cmp  byte [HDR + 10], 8
    jne  .nopal
    mov  ax, 0x4F08                 ; 8-bit DAC if possible
    mov  bx, 0x0800
    int  0x10
    mov  byte [dacshift], 2
    cmp  ax, 0x004F
    jne  .setpal
    cmp  bh, 8
    jne  .setpal
    mov  byte [dacshift], 0
.setpal:
    mov  dx, 0x3C8
    xor  al, al
    out  dx, al
    inc  dx
    mov  si, HDR + 256
    mov  bx, 768
.p: lodsb
    mov  cl, [dacshift]
    shr  al, cl
    out  dx, al
    dec  bx
    jnz  .p
.nopal:
    cmp  byte [useext], 0
    je   .nou
    call unreal
.nou:
    mov  dword [dst], 0
    mov  dword [xptr], EXT_BASE
    mov  eax, [lsec]
    shl  eax, 9
    mov  [left], eax
    mov  dword [lba], DATA_LBA
    mov  word [curbank], 0xFFFF
    cmp  byte [useext], 0
    jne  .cp

    ; ---- direct mode: disk -> buffer -> video memory, chunk by chunk ----
.dl:
    mov  ecx, [left]
    test ecx, ecx
    jz   .shown
    cmp  ecx, 32768
    jbe  .d1
    mov  ecx, 32768
.d1:
    mov  [chunk], ecx
    call bank
    mov  eax, [lba]
    mov  ecx, [chunk]
    shr  ecx, 9
    xor  bx, bx
    mov  dx, BUF_SEG
    mov  es, dx
    call read
    mov  eax, [r_lba]
    mov  [lba], eax
    push ds
    mov  ax, BUF_SEG
    mov  ds, ax
    mov  ax, [winseg]
    mov  es, ax
    xor  si, si
    mov  di, [dst]                  ; low 16 bits: offset inside the window
    mov  cx, [chunk]
    shr  cx, 1
    rep  movsw
    pop  ds
    xor  ax, ax
    mov  es, ax
    mov  eax, [chunk]
    add  [dst], eax
    sub  [left], eax
    jmp  .dl

    ; ---- extended memory -> video memory ----
.cp:
    mov  ecx, [left]
    test ecx, ecx
    jz   .shown
    cmp  ecx, 32768                 ; chunks never cross a 64KB bank
    jbe  .c1
    mov  ecx, 32768
.c1:
    mov  [chunk], ecx
    call bank
    movzx edi, word [winseg]
    shl  edi, 4
    movzx eax, word [dst]
    add  edi, eax
    mov  esi, [xptr]
    mov  ecx, [chunk]
    add  ecx, 3
    shr  ecx, 2
    a32 rep movsd
    mov  eax, [chunk]
    add  [dst], eax
    add  [xptr], eax
    sub  [left], eax
    jmp  .cp
.shown:
    xor  ax, ax                     ; the picture stays; any key reboots
    int  0x16
    int  0x19
    jmp  hang

bank:                               ; select the 64KB bank that holds [dst]
    mov  eax, [dst]
    shr  eax, 16
    cmp  ax, [curbank]
    je   .r
    mov  [curbank], ax
    mul  word [step]
    mov  dx, ax
    xor  bx, bx
    mov  bl, [win]
    mov  ax, 0x4F05
    int  0x10
    cmp  byte [useext], 0
    je   .r
    call unreal
.r: ret

; CF = 1 if the image cannot be buffered in extended memory (A20 will not
; open, no memory above 1MB, or too little of it).
ext_check:
    call a20_enable
    jc   .no
    mov  ah, 0x88
    clc
    int  0x15
    jc   .no
    movzx eax, ax
    mov  edx, [lsec]
    inc  edx
    shr  edx, 1                     ; KB needed
    cmp  eax, edx
    jb   .no
    clc
    ret
.no:
    stc
    ret

; ---------------- A20 gate ----------------
a20_check:                          ; CF = 1 if A20 is enabled
    push ds
    push es
    xor  ax, ax
    mov  ds, ax
    mov  ax, 0xFFFF
    mov  es, ax
    mov  al, [ds:0x500]
    mov  ah, [es:0x510]
    push ax
    mov  byte [ds:0x500], 0x00
    mov  byte [es:0x510], 0xFF
    cmp  byte [ds:0x500], 0xFF      ; wrapped around -> A20 off
    pop  ax
    mov  [ds:0x500], al
    mov  [es:0x510], ah
    pop  es
    pop  ds
    je   .off
    stc
    ret
.off:
    clc
    ret

a20_enable:                         ; CF = 0 on success, 1 if A20 will not open
    call a20_check
    jc   .ok
    mov  ax, 0x2401
    int  0x15
    call a20_check
    jc   .ok
    in   al, 0x92
    test al, 2
    jnz  .kbc
    or   al, 2
    and  al, 0xFE
    out  0x92, al
    call a20_check
    jc   .ok
.kbc:
    call kbc_wait
    mov  al, 0xD1
    out  0x64, al
    call kbc_wait
    mov  al, 0xDF
    out  0x60, al
    call kbc_wait
    call a20_check
    jc   .ok
    stc
    ret
.ok:
    clc
    ret

kbc_wait:
    mov  cx, 0xFFFF
.w: in   al, 0x64
    test al, 2
    jz   .r
    loop .w
.r: ret

; ---------------- unreal mode ----------------
; Loads 4GB limits into DS/ES/FS/GS (base 0) and returns to real mode. The
; limits survive real-mode segment loads, so [esi]-style access to extended
; memory works with plain DS/ES = 0.
unreal:
    cli
    lgdt [gdtr]
    mov  eax, cr0
    or   al, 1
    mov  cr0, eax
    jmp  short $ + 2
    mov  bx, 8
    mov  ds, bx
    mov  es, bx
    mov  fs, bx
    mov  gs, bx
    and  al, 0xFE
    mov  cr0, eax
    jmp  short $ + 2
    xor  ax, ax
    mov  ds, ax
    mov  es, ax
    mov  fs, ax
    mov  gs, ax
    sti
    ret

gdtr:
    dw 15
    dd gdt
gdt:
    dq 0
    dq 0x00CF92000000FFFF           ; data, base 0, limit 4GB


msg_loading: db 'Please be patient...', 0

vmode:    dw 0
step:     dw 1
winseg:   dw 0xA000
curbank:  dw 0
nsec:     dw 0
win:      db 0
dacshift: db 0
lsec:     dd 0
remain:   dd 0
lba:      dd 0
dst:      dd 0
xptr:     dd 0
done:     dd 0
left:     dd 0
chunk:    dd 0
useext:   db 0

times 512 * (1 + STAGE2_SECTORS) - ($ - $$) db 0

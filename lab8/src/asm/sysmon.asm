
;   System V AMD64 ABI
;   целочисленные аргументы : RDI, RSI, RDX, RCX, R8, R9
;   аргументы double        : XMM0..XMM7
;   возвращаемое значение   : RAX (целое) / XMM0 (double)
;   callee-saved            : RBX, RBP, R12-R15 (обязаны сохранять)
;   syscall портит          : RCX (адрес возврата), R11 (rflags)
;
;   C-bindings
;   asm_get_cpu_vendor(char* buf, int size)      -> int  длина
;   asm_get_cpu_brand (char* buf, int size)      -> int  длина
;   asm_get_cpu_signature(int* fam, int* mod, int* step) -> raw EAX
;   asm_get_mem_info(long* total_kb, long* avail_kb)     -> 0 / -1
;   asm_get_disk_free(const char* path, long* free_b, long* total_b) -> 0 / -1
;   asm_get_cpu_load(void)                       -> int, % (0..100)
;   asm_get_disk_activity(unsigned long* rd_sect, unsigned long* wr_sect) -> 0/-1
;   asm_get_cpu_temp_c(void)                     -> double градусы (или -1.0)
;   asm_print_str(const char* s)                 -> int, выведено байт
;   asm_print_long(long v)                       -> int, выведено байт
;   asm_sysinfo_report(const char* disk_path)    -> int 0 (печатает отчёт)
; ============================================================================

BITS 64
default rel

section .data

; пути
p_meminfo    db "/proc/meminfo", 0
p_stat       db "/proc/stat", 0
p_diskstats  db "/proc/diskstats", 0
p_thermal0   db "/sys/class/thermal/thermal_zone0/temp", 0
p_hwmon_pre  db "/sys/class/hwmon/hwmon", 0
p_hwmon_post db "/temp1_input", 0

k_memtotal   db "MemTotal:", 0
k_memavail   db "MemAvailable:", 0
k_memfree    db "MemFree:", 0

s_hdr   db 10, "=== Системная информация (sysmon.asm, Linux x86-64, syscall) ===", 10, 0
s_cpu   db "CPU vendor       : ", 0
s_brd   db "CPU brand        : ", 0
s_fam   db "CPU family       : ", 0
s_mod   db "CPU model        : ", 0
s_stp   db "CPU stepping     : ", 0
s_mtot  db "MemTotal, kB     : ", 0
s_mavl  db "MemAvailable, kB : ", 0
s_dpath db "Disk ", 0
s_dfree db " free, bytes     : ", 0
s_dtot  db " total, bytes    : ", 0
s_mna   db "MemTotal, kB     : n/a", 10, 0
s_dna   db "Disk             : n/a (statfs вернул ошибку)", 10, 0
s_tna   db "CPU temp, C      : n/a (датчик /sys/class/thermal|hwmon не найден)", 10, 0
s_dot   db ".", 0
s_nl    db 10, 0

section .rodata
d1000   dq 1000.0
dten    dq 10.0
dhalf   dq 0.5
dzero   dq 0.0

section .bss
g_membuf     resb 8193                 ; содержимое /proc/meminfo (+1 под '\0')
g_stbuf      resb 8193                 ; содержимое /proc/stat
g_dskbuf     resb 65537                ; содержимое /proc/diskstats
g_tmpbuf     resb 96                   ; временный буфер строк
g_tempval    resb 64                   ; содержимое файла температуры
g_statfs     resb 144                  ; struct statfs (x86-64, 120 байт)
g_vbuf       resb 64                   ; vendor для отчёта
g_bbuf       resb 64                   ; brand для отчёта
g_sinfo      resq 8                    ; площадка под значения отчёта
g_prev_total resq 1                    ; сумма тиков CPU на прошлом опросе
g_prev_idle  resq 1                    ; сумма «простойных» тиков
g_has_prev   resq 1                    ; флаг: есть ли данные прошлого опроса
g_numbuf     resb 32                   ; буфер для десятичного вывода

section .text

global asm_get_cpu_vendor
global asm_get_cpu_brand
global asm_get_cpu_signature
global asm_get_mem_info
global asm_get_disk_free
global asm_get_cpu_load
global asm_get_disk_activity
global asm_get_cpu_temp_c
global asm_print_str
global asm_print_long
global asm_sysinfo_report

; ----------------------------------------------------------------------------
; strlen(rdi = строка) -> rax = длина
; ----------------------------------------------------------------------------
strlen:
        xor     eax, eax
.l:     cmp     byte [rdi + rax], 0
        je      .done
        inc     rax
        jmp     .l
.done:  ret

; ----------------------------------------------------------------------------
; strcpy(rdi = dst, rsi = src) -> rdi указывает на терминирующий '\0'
; ----------------------------------------------------------------------------
strcpy:
        movzx   eax, byte [rsi]
        mov     [rdi], al
        test    al, al
        jz      .done
        inc     rdi
        inc     rsi
        jmp     strcpy
.done:  ret

; ----------------------------------------------------------------------------
; skip_spaces(rdi = ptr) -> rax = ptr, пропустив пробелы/табуляции
; ----------------------------------------------------------------------------
skip_spaces:
        movzx   eax, byte [rdi]
        cmp     eax, ' '
        jne     .done
        inc     rdi
        jmp     skip_spaces
.done:  mov     rax, rdi
        ret

; ----------------------------------------------------------------------------
; skip_token(rdi = ptr) -> rax = ptr после очередного слова
; (слово = символы > ' '; конец слова — пробел, '\n' или '\0')
; ----------------------------------------------------------------------------
skip_token:
        movzx   eax, byte [rdi]
        cmp     eax, ' '
        jbe     .done
        inc     rdi
        jmp     skip_token
.done:  mov     rax, rdi
        ret

; ----------------------------------------------------------------------------
; parse_uint(rdi = ptr на первую цифру) -> rax = число, rsi = ptr после числа
; Классический приём: value = value*10 + цифра.
; ----------------------------------------------------------------------------
parse_uint:
        xor     eax, eax
.loop:  movzx   edx, byte [rdi]
        sub     edx, '0'
        cmp     edx, 9
        ja      .done
        imul    rax, rax, 10
        add     rax, rdx
        inc     rdi
        jmp     .loop
.done:  mov     rsi, rdi
        ret

; ----------------------------------------------------------------------------
; find_sub(rdi=buf, rsi=buflen, rdx=key, rcx=keylen)
;     -> rax = смещение первого вхождения | -1
; ----------------------------------------------------------------------------
find_sub:
        xor     r8, r8
        mov     r9, rsi
        sub     r9, rcx
        jl      .nf
.loop:  lea     r11, [rdi + r8]
        xor     r10, r10
.cmp:   mov     al, [r11 + r10]
        cmp     al, [rdx + r10]
        jne     .next
        inc     r10
        cmp     r10, rcx
        jb      .cmp
        mov     rax, r8
        ret
.next:  inc     r8
        cmp     r8, r9
        jbe     .loop
.nf:    mov     rax, -1
        ret

; ----------------------------------------------------------------------------
; open_read_file(rdi=путь, rsi=буфер, rdx=размер буфера) -> rax=байт | -1
; Здесь: syscall open(2) + read(0) + close(3). Буфер завершается '\0'.
; ----------------------------------------------------------------------------
open_read_file:
        push    rbx
        push    r12
        push    r13
        mov     rbx, rsi                ; буфер
        mov     r12, rdx                ; размер
        mov     eax, 2                  ; __NR_open
        xor     esi, esi                ; O_RDONLY
        xor     edx, edx
        syscall
        test    rax, rax
        js      .err                    ; < 0 — ошибка (например, файла нет)
        mov     r13, rax                ; fd
        xor     eax, eax                ; __NR_read
        mov     rdi, r13
        mov     rsi, rbx
        mov     rdx, r12
        syscall
        mov     r12, rax                ; прочитано байт
        mov     eax, 3                  ; __NR_close
        mov     rdi, r13
        syscall
        test    r12, r12
        js      .err
        mov     byte [rbx + r12], 0     ; гарантируем '\0' в конце
        mov     rax, r12
        pop     r13
        pop     r12
        pop     rbx
        ret
.err:   mov     rax, -1
        pop     r13
        pop     r12
        pop     rbx
        ret

; ----------------------------------------------------------------------------
; read_temp_path(rdi = путь к файлу температуры) -> rax = milli-°C | -1
; ----------------------------------------------------------------------------
read_temp_path:
        push    rbx
        push    r12
        sub     rsp, 8
        mov     rbx, rdi
        mov     rdi, rbx
        lea     rsi, [g_tempval]
        mov     rdx, 63
        call    open_read_file
        test    rax, rax
        js      .fail
        lea     rdi, [g_tempval]
        call    skip_spaces
        mov     rdi, rax
        call    parse_uint              ; rax = значение в milli-°C
        add     rsp, 8
        pop     r12
        pop     rbx
        ret
.fail:  mov     rax, -1
        add     rsp, 8
        pop     r12
        pop     rbx
        ret

; ----------------------------------------------------------------------------
; int asm_get_cpu_vendor(char* buf, int size)
; ----------------------------------------------------------------------------
asm_get_cpu_vendor:
        push    rbx                     ; cpuid затрёт EBX — сохраняем
        push    r12
        push    r13
        mov     r12, rdi                ; dest
        mov     r13d, esi               ; size
        xor     eax, eax                ; лист 0
        cpuid
        lea     rdi, [g_tmpbuf]
        mov     [rdi],     ebx          ; порядок байт: EBX, EDX, ECX !
        mov     [rdi+4],   edx
        mov     [rdi+8],   ecx
        mov     byte [rdi+12], 0
        ; копируем min(size-1, 12) байт + '\0'
        mov     rcx, r13
        test    rcx, rcx
        jz      .done0
        dec     rcx
        cmp     rcx, 12
        jbe     .len_ok
        mov     ecx, 12
.len_ok:
        xor     rdx, rdx
.cp:    cmp     rdx, rcx
        jae     .nul
        mov     al, [rdi + rdx]
        mov     [r12 + rdx], al
        inc     rdx
        jmp     .cp
.nul:   mov     byte [r12 + rcx], 0
        mov     rax, rcx
        pop     r13
        pop     r12
        pop     rbx
        ret
.done0: xor     eax, eax
        pop     r13
        pop     r12
        pop     rbx
        ret

; ----------------------------------------------------------------------------
; int asm_get_cpu_brand(char* buf, int size)
; ----------------------------------------------------------------------------
asm_get_cpu_brand:
        push    rbx
        push    r12
        push    r13
        mov     r12, rdi                ; dest
        mov     r13d, esi               ; size
        mov     eax, 0x80000000
        cpuid
        cmp     eax, 0x80000004         ; есть ли расширенные листы?
        jb      .unsup
        mov     eax, 0x80000002
        cpuid
        mov     [g_tmpbuf+0],  eax
        mov     [g_tmpbuf+4],  ebx
        mov     [g_tmpbuf+8],  ecx
        mov     [g_tmpbuf+12], edx
        mov     eax, 0x80000003
        cpuid
        mov     [g_tmpbuf+16], eax
        mov     [g_tmpbuf+20], ebx
        mov     [g_tmpbuf+24], ecx
        mov     [g_tmpbuf+28], edx
        mov     eax, 0x80000004
        cpuid
        mov     [g_tmpbuf+32], eax
        mov     [g_tmpbuf+36], ebx
        mov     [g_tmpbuf+40], ecx
        mov     [g_tmpbuf+44], edx
        mov     byte [g_tmpbuf+48], 0
        lea     r11, [g_tmpbuf]
        mov     rcx, 48                 ; длина после обрезки пробелов
.trim:  test    rcx, rcx
        jz      .trim_done
        mov     al, [r11 + rcx - 1]
        cmp     al, ' '
        jne     .trim_done
        dec     rcx
        jmp     .trim
.trim_done:
        ; копируем min(size-1, rcx) байт
        mov     rdx, r13
        test    rdx, rdx
        jz      .done0
        dec     rdx
        cmp     rdx, rcx
        jbe     .len_ok
        mov     rdx, rcx
.len_ok:
        xor     r8, r8
.cp:    cmp     r8, rdx
        jae     .nul
        mov     al, [r11 + r8]
        mov     [r12 + r8], al
        inc     r8
        jmp     .cp
.nul:   mov     byte [r12 + rdx], 0
        mov     rax, rdx
        pop     r13
        pop     r12
        pop     rbx
        ret
.unsup: mov     byte [r12], 0
        xor     eax, eax
        pop     r13
        pop     r12
        pop     rbx
        ret
.done0: xor     eax, eax
        pop     r13
        pop     r12
        pop     rbx
        ret

; ----------------------------------------------------------------------------
; int asm_get_cpu_signature(int* family, int* model, int* stepping)
; ----------------------------------------------------------------------------
asm_get_cpu_signature:
        push    rbx
        push    r12
        push    r13
        push    r14
        mov     r12, rdi                ; family*
        mov     r13, rsi                ; model*
        mov     r14, rdx                ; stepping*
        mov     eax, 1                  ; лист 1
        cpuid
        mov     r8d, eax                ; сигнатура целиком (вернём в rax)
        mov     ecx, eax
        and     ecx, 0xF
        mov     [r14], ecx              ; stepping = EAX[3:0]
        mov     ecx, eax
        shr     ecx, 4
        and     ecx, 0xF
        mov     r9d, ecx                ; базовая модель = EAX[7:4]
        mov     ecx, eax
        shr     ecx, 8
        and     ecx, 0xF
        mov     r10d, ecx               ; базовое семейство = EAX[11:8]
        cmp     r10d, 0xF
        jne     .fam_done
        mov     ecx, eax
        shr     ecx, 20
        and     ecx, 0xFF
        add     r10d, ecx               ; + расширенное семейство
.fam_done:
        cmp     r10d, 0xF
        jne     .mod_done
        mov     ecx, eax
        shr     ecx, 16
        and     ecx, 0xF
        shl     ecx, 4
        or      r9d, ecx                ; модель = (ext<<4) | base
.mod_done:
        mov     [r12], r10d             ; family
        mov     [r13], r9d              ; model
        mov     eax, r8d
        pop     r14
        pop     r13
        pop     r12
        pop     rbx
        ret

; ----------------------------------------------------------------------------
; int asm_get_mem_info(long* total_kb, long* avail_kb)
; ----------------------------------------------------------------------------
asm_get_mem_info:
        push    rbx
        push    r12
        push    r13
        push    r14
        sub     rsp, 8                  ; выравнивание стека на 16 байт
        mov     rbx, rdi                ; total_kb*
        mov     r12, rsi                ; avail_kb*
        lea     rdi, [p_meminfo]
        lea     rsi, [g_membuf]
        mov     rdx, 8192
        call    open_read_file
        test    rax, rax
        js      .fail
        mov     r14, rax                ; длина файла

        ; ---- MemTotal ----
        lea     rdi, [g_membuf]
        mov     rsi, r14
        lea     rdx, [k_memtotal]
        mov     ecx, 9
        call    find_sub
        cmp     rax, -1
        je      .fail
        lea     rdi, [g_membuf]
        add     rdi, rax                ; смещение вхождения
        add     rdi, rcx                ; + длина ключа (rcx сохранён find_sub)
.sk1:   movzx   eax, byte [rdi]
        cmp     eax, ' '
        ja      .d1                     ; дошли до числа
        inc     rdi
        jmp     .sk1
.d1:    call    parse_uint
        mov     [rbx], rax

        lea     rdi, [g_membuf]
        mov     rsi, r14
        lea     rdx, [k_memavail]
        mov     ecx, 13
        call    find_sub
        cmp     rax, -1
        jne     .got
        lea     rdx, [k_memfree]
        mov     ecx, 8
        call    find_sub
        cmp     rax, -1
        je      .fail
.got:   lea     rdi, [g_membuf]
        add     rdi, rax
        add     rdi, rcx
.sk2:   movzx   eax, byte [rdi]
        cmp     eax, ' '
        ja      .d2
        inc     rdi
        jmp     .sk2
.d2:    call    parse_uint
        mov     [r12], rax
        xor     eax, eax                ; успех
        add     rsp, 8
        pop     r14
        pop     r13
        pop     r12
        pop     rbx
        ret
.fail:  mov     rax, -1
        add     rsp, 8
        pop     r14
        pop     r13
        pop     r12
        pop     rbx
        ret

; ============================================================================
;  Linux — syscall statfs(137) и структура struct statfs)
; Смещения полей struct statfs (x86-64):
;   +0  f_type   +8  f_bsize  +16 f_blocks  +24 f_bfree  +32 f_bavail
; ----------------------------------------------------------------------------
asm_get_disk_free:
        push    rbx
        push    r12
        push    r13
        mov     rbx, rsi                ; free_b*
        mov     r12, rdx                ; total_b*
        mov     r13, rdi                ; путь
        mov     eax, 137                ; __NR_statfs
        mov     rdi, r13
        lea     rsi, [g_statfs]
        syscall
        test    rax, rax
        js      .fail
        mov     rax, [g_statfs + 32]    ; f_bavail (доступно обычному юзеру)
        imul    rax, [g_statfs + 8]     ; * f_bsize
        mov     [rbx], rax
        mov     rax, [g_statfs + 16]    ; f_blocks (всего блоков)
        imul    rax, [g_statfs + 8]
        mov     [r12], rax
        xor     eax, eax
        pop     r13
        pop     r12
        pop     rbx
        ret
.fail:  mov     rax, -1
        pop     r13
        pop     r12
        pop     rbx
        ret

; ============================================================================
;    считаем тики из /proc/stat и сравниваем два соседних опроса)
; Первая строка /proc/stat:
;   cpu  user nice system idle iowait irq softirq steal guest guest_nice
;   total = сумма всех полей, idle = idle + iowait
;   load% = 100 * (busy) / dt, busy = dt_total - dt_idle
; ----------------------------------------------------------------------------
asm_get_cpu_load:
        push    rbp
        push    r12
        push    r13
        lea     rdi, [p_stat]
        lea     rsi, [g_stbuf]
        mov     rdx, 8192
        call    open_read_file
        test    rax, rax
        js      .fail
        lea     rdi, [g_stbuf]
.sk_cpu:                                ; пропустить слово "cpu"
        movzx   eax, byte [rdi]
        cmp     eax, ' '
        je      .sk_done
        inc     rdi
        jmp     .sk_cpu
.sk_done:
        xor     rbp, rbp                ; номер поля 0..9
        xor     r12, r12                ; total
        xor     r13, r13                ; idle + iowait
.fld:   call    skip_spaces
        mov     rdi, rax
        call    parse_uint
        mov     rdi, rsi
        add     r12, rax                ; total += поле
        cmp     rbp, 3                  ; поле 3 = idle
        je      .is_idle
        cmp     rbp, 4                  ; поле 4 = iowait
        je      .is_idle
        jmp     .nxt
.is_idle:
        add     r13, rax
.nxt:   inc     rbp
        cmp     rbp, 10
        jb      .fld

        ; сравнение с предыдущим опросом (хранится в .bss)
        cmp     qword [g_has_prev], 0
        je      .first
        mov     rax, r12
        sub     rax, [g_prev_total]     ; dt_total
        jz      .zero                   ; дискретизация ещё не прошла
        mov     r9, rax
        mov     rax, r13
        sub     rax, [g_prev_idle]      ; dt_idle
        cmp     rax, r9
        jbe     .ok
        xor     eax, eax                ; аномалия -> 0%
        jmp     .store
.ok:    mov     r8, r9
        sub     r8, rax                 ; busy
        mov     rax, r8
        imul    rax, rax, 100
        xor     edx, edx
        div     r9                      ; load% = busy*100/dt_total
        cmp     rax, 100
        jbe     .store
        mov     eax, 100                ; ограничить сверху
        jmp     .store
.zero:  xor     eax, eax
        jmp     .store
.first: xor     eax, eax                ; первый опрос — нет базы
.store: mov     [g_prev_total], r12
        mov     [g_prev_idle], r13
        mov     qword [g_has_prev], 1
        pop     r13
        pop     r12
        pop     rbp
        ret
.fail:  mov     rax, -1
        pop     r13
        pop     r12
        pop     rbp
        ret

; ============================================================================
; ДИСКОВАЯ АКТИВНОСТЬ (Linux — /proc/diskstats).
; Суммируем секторы чтения/записи по всем целым дискам.
; Формат строки: major minor name rd rd_merg sect_rd ms_rd wr wr_merg sect_wr ...
; Разделы (имя кончается цифрой) пропускаем, кроме nvme*n1.
; ----------------------------------------------------------------------------
asm_get_disk_activity:
        push    rbx
        push    r12
        push    r13
        push    r14
        push    r15
        mov     rbx, rdi                ; rd_sectors*
        mov     r12, rsi                ; wr_sectors*
        lea     rdi, [p_diskstats]
        lea     rsi, [g_dskbuf]
        mov     rdx, 65536
        call    open_read_file
        test    rax, rax
        js      .fail
        lea     r15, [g_dskbuf]
        add     r15, rax                ; конец данных
        lea     rdi, [g_dskbuf]
        xor     r13, r13                ; сумма секторов чтения
        xor     r14, r14                ; сумма секторов записи
.line:  cmp     rdi, r15
        jae     .finish
        call    skip_spaces
        mov     rdi, rax
        cmp     rdi, r15
        jae     .finish
        call    skip_token              ; major
        mov     rdi, rax
        call    skip_spaces
        mov     rdi, rax
        call    skip_token              ; minor
        mov     rdi, rax
        call    skip_spaces
        mov     rdi, rax
        mov     r8, rdi                 ; начало имени
        call    skip_token              ; name -> rax = конец имени
        mov     r9, rax

        ; --- фильтр: имя кончается цифрой -> раздел, пропускаем;
        ;     исключение: предыдущий символ 'n' (nvme0n1 — целый диск)
        movzx   ecx, byte [r9 - 1]
        sub     ecx, '0'
        cmp     ecx, 9
        ja      .keep                   ; последняя буква — не цифра
        mov     rcx, r9
        sub     rcx, r8                 ; длина имени
        cmp     rcx, 2
        jb      .skip_line
        movzx   ecx, byte [r9 - 2]
        cmp     ecx, 'n'
        je      .keep
.skip_line:
        mov     rdi, r9
.eol1:  cmp     rdi, r15
        jae     .finish
        movzx   eax, byte [rdi]
        inc     rdi
        cmp     eax, 10                 ; '\n'
        jne     .eol1
        jmp     .line
.keep:  ; --- rd rd_merg skip, sect_rd parse ---
        mov     rdi, r9
        call    skip_spaces
        mov     rdi, rax
        call    skip_token
        mov     rdi, rax
        call    skip_spaces
        mov     rdi, rax
        call    skip_token
        mov     rdi, rax
        call    skip_spaces
        mov     rdi, rax
        call    parse_uint              ; секторов прочитано
        add     r13, rax
        mov     rdi, rsi
        ; --- ms_rd wr wr_merg skip, sect_wr parse ---
        call    skip_spaces
        mov     rdi, rax
        call    skip_token
        mov     rdi, rax
        call    skip_spaces
        mov     rdi, rax
        call    skip_token
        mov     rdi, rax
        call    skip_spaces
        mov     rdi, rax
        call    skip_token
        mov     rdi, rax
        call    skip_spaces
        mov     rdi, rax
        call    parse_uint              ; секторов записано
        add     r14, rax
        mov     rdi, rsi
.eol2:  cmp     rdi, r15
        jae     .finish
        movzx   eax, byte [rdi]
        inc     rdi
        cmp     eax, 10
        jne     .eol2
        jmp     .line
.finish:
        mov     [rbx], r13
        mov     [r12], r14
        xor     eax, eax
        pop     r15
        pop     r14
        pop     r13
        pop     r12
        pop     rbx
        ret
.fail:  mov     rax, -1
        pop     r15
        pop     r14
        pop     r13
        pop     r12
        pop     rbx
        ret

; ============================================================================
; ТЕМПЕРАТУРА ПРОЦЕССОРА (Linux — /sys/class/thermal/thermal_zone0/temp или
;    /sys/class/hwmon/hwmonN/temp1_input, значение в milli-°C)
; ----------------------------------------------------------------------------
asm_get_cpu_temp_c:
        push    rbx
        push    r12
        push    r13
        lea     rdi, [p_thermal0]
        call    read_temp_path
        cmp     rax, 0
        jge     .found
        xor     r12, r12                ; перебор hwmon0..hwmon9
.hw:    cmp     r12, 10
        jae     .none
        lea     rdi, [g_tmpbuf]
        lea     rsi, [p_hwmon_pre]
        call    strcpy
        mov     eax, '0'
        add     eax, r12d
        mov     [rdi], al               ; цифра вместо '\0'
        inc     rdi
        mov     byte [rdi], 0
        lea     rsi, [p_hwmon_post]
        call    strcpy
        lea     rdi, [g_tmpbuf]
        call    read_temp_path
        cmp     rax, 0
        jge     .found
        inc     r12
        jmp     .hw
.none:  mov     rax, -1
        cvtsi2sd xmm0, rax             ; -1.0 -> «датчик не найден»
        pop     r13
        pop     r12
        pop     rbx
        ret
.found: cvtsi2sd xmm0, rax
        divsd   xmm0, [d1000]           ; milli-°C -> °C
        pop     r13
        pop     r12
        pop     rbx
        ret

; ----------------------------------------------------------------------------
; int asm_print_str(const char* s) -> выведено байт
; ----------------------------------------------------------------------------
asm_print_str:
        push    rbx
        mov     rbx, rdi
        call    strlen
        mov     rdx, rax                ; длина
        mov     eax, 1                  ; __NR_write
        mov     edi, 1                  ; stdout
        mov     rsi, rbx
        syscall
        pop     rbx
        ret

; ----------------------------------------------------------------------------
; int asm_print_long(long v) -> выведено байт
asm_print_long:
        push    rbx
        push    r12
        sub     rsp, 8
        lea     rbx, [g_numbuf + 31]    ; пишем с конца буфера
        mov     byte [rbx], 0
        mov     rax, rdi
        xor     r12, r12                ; флаг минуса
        test    rax, rax
        jns     .pos
        mov     r12, 1
        neg     rax
.pos:   cmp     rax, 0
        jne     .dig
        dec     rbx
        mov     byte [rbx], '0'         ; особый случай: 0
        jmp     .sign
.dig:   test    rax, rax
        jz      .sign
        xor     edx, edx
        mov     ecx, 10
        div     rcx                     ; rax=частное, rdx=остаток
        add     dl, '0'
        dec     rbx
        mov     [rbx], dl
        jmp     .dig
.sign:  test    r12, r12
        jz      .pr
        dec     rbx
        mov     byte [rbx], '-'
.pr:    mov     rdi, rbx
        call    asm_print_str
        add     rsp, 8
        pop     r12
        pop     rbx
        ret

; ============================================================================
;    int asm_sysinfo_report(const char* disk_path)
; ============================================================================
asm_sysinfo_report:
        push    rbx
        mov     rbx, rdi                ; путь диска (например "/")

        lea     rdi, [s_hdr]
        call    asm_print_str

        ; ---- производитель CPU ----
        lea     rdi, [g_vbuf]
        mov     esi, 64
        call    asm_get_cpu_vendor
        lea     rdi, [s_cpu]
        call    asm_print_str
        lea     rdi, [g_vbuf]
        call    asm_print_str
        lea     rdi, [s_nl]
        call    asm_print_str

        ; ---- бренд CPU ----
        lea     rdi, [g_bbuf]
        mov     esi, 64
        call    asm_get_cpu_brand
        lea     rdi, [s_brd]
        call    asm_print_str
        lea     rdi, [g_bbuf]
        call    asm_print_str
        lea     rdi, [s_nl]
        call    asm_print_str

        ; ---- family/model/stepping ----
        lea     rdi, [g_sinfo]
        lea     rsi, [g_sinfo+4]
        lea     rdx, [g_sinfo+8]
        call    asm_get_cpu_signature
        lea     rdi, [s_fam]
        call    asm_print_str
        mov     edi, [g_sinfo]
        call    asm_print_long
        lea     rdi, [s_nl]
        call    asm_print_str
        lea     rdi, [s_mod]
        call    asm_print_str
        mov     edi, [g_sinfo+4]
        call    asm_print_long
        lea     rdi, [s_nl]
        call    asm_print_str
        lea     rdi, [s_stp]
        call    asm_print_str
        mov     edi, [g_sinfo+8]
        call    asm_print_long
        lea     rdi, [s_nl]
        call    asm_print_str

        ; ---- оперативная память ----
        lea     rdi, [g_sinfo+16]
        lea     rsi, [g_sinfo+24]
        call    asm_get_mem_info
        test    rax, rax
        js      .mem_na
        lea     rdi, [s_mtot]
        call    asm_print_str
        mov     rdi, [g_sinfo+16]
        call    asm_print_long
        lea     rdi, [s_nl]
        call    asm_print_str
        lea     rdi, [s_mavl]
        call    asm_print_str
        mov     rdi, [g_sinfo+24]
        call    asm_print_long
        lea     rdi, [s_nl]
        call    asm_print_str
        jmp     .disk
.mem_na:
        lea     rdi, [s_mna]
        call    asm_print_str

        ; ---- диск ----
.disk:  mov     rdi, rbx
        lea     rsi, [g_sinfo+32]
        lea     rdx, [g_sinfo+40]
        call    asm_get_disk_free
        test    rax, rax
        js      .disk_na
        lea     rdi, [s_dpath]
        call    asm_print_str
        mov     rdi, rbx
        call    asm_print_str
        lea     rdi, [s_dfree]
        call    asm_print_str
        mov     rdi, [g_sinfo+32]
        call    asm_print_long
        lea     rdi, [s_nl]
        call    asm_print_str
        lea     rdi, [s_dtot]
        call    asm_print_str
        mov     rdi, [g_sinfo+40]
        call    asm_print_long
        lea     rdi, [s_nl]
        call    asm_print_str
        jmp     .temp
.disk_na:
        lea     rdi, [s_dna]
        call    asm_print_str

        ; ---- температура: милли-°C -> целая и дробная части ----
.temp:  call    asm_get_cpu_temp_c      ; -> xmm0, °C
        comisd  xmm0, [dzero]
        jb      .temp_na
        mulsd   xmm0, [dten]            ; *10
        addsd   xmm0, [dhalf]           ; +0.5 — округление к ближайшему
        cvttsd2si rax, xmm0             ; t10 = температура*10 (целое)
        mov     ecx, 10
        xor     edx, edx
        div     rcx                     ; rax = целая часть, rdx = десятые
        mov     [g_tmpbuf+8], rdx       ; остаток до вызовов, портящих rdx
        mov     rdi, rax
        call    asm_print_long
        lea     rdi, [s_dot]
        call    asm_print_str
        mov     rdi, [g_tmpbuf+8]
        call    asm_print_long
        lea     rdi, [s_nl]
        call    asm_print_str
        jmp     .end
.temp_na:
        lea     rdi, [s_tna]
        call    asm_print_str
.end:   xor     eax, eax
        pop     rbx
        ret

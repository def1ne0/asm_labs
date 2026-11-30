.model  tiny
.code
org 100h

STACK_SIZE      equ     200h
STACK_TOP       equ     PROG_LEN + 100h + STACK_SIZE
KEEP_PARAS      equ     (STACK_TOP shr 4) + 1 ; размер проги в параграфах

start:
    mov     psp_seg, cs     ; CS=DS=ES=SS=PSP
    mov     sp, STACK_TOP

    mov     ah, 4Ah
    mov     bx, KEEP_PARAS
    int     21h
    jnc     mem_ok
    mov     exit_code, 3
    mov     err_code, ax
    mov     bx, offset mem_err_tbl
    call    map_err
    mov     err_text, ax
    call    start_line
    mov     msg_ptr, offset s_err_mem
    call    append_msg
    mov     ax, err_code
    mov     num_val, ax
    call    append_num
    mov     msg_ptr, offset s_close
    call    append_msg
    mov     ax, err_text
    mov     msg_ptr, ax
    call    append_msg
    call    print_line
    jmp     do_exit

mem_ok:
    call    get_self_path

    call    parse_args
    jc      do_exit

    cmp     cur_k, 1
    jne     no_banner
    call    print_banner
no_banner:
    call    print_started

    mov     ax, cur_k
    cmp     ax, total_n
    ja      no_exec
    call    do_exec
no_exec:
    call    print_finished
do_exit:
    mov     al, exit_code
    mov     ah, 4Ch
    int     21h

; ---------------------------------------------------------------------
; do_exec - запуск следующей копии (4Bh AL=00h).
;   DS:DX - ASCIZ-строка с именем программы (полный путь к себе);
;   ES:BX - блок параметров EPB:
;     +00h (слово)  сегмент окружения (0 - копировать текущее);
;     +02h (4 байта) адрес командной строки для нового процесса;
;     +06h (4 байта) адрес первого FCB (PSP:5Ch);
;     +0Ah (4 байта) адрес второго FCB (PSP:6Ch).
; ---------------------------------------------------------------------
do_exec:
    call    build_child_cmdline
    mov     ax, cs
    mov     word ptr epb+4, ax      ; сегмент командной строки
    mov     word ptr epb+8, ax      ; сегмент первого FCB
    mov     word ptr epb+0Ch, ax    ; сегмент второго FCB
    mov     ax, 4B00h               ; AH=4Bh, AL=00h
    mov     dx, offset self_path    ; DS:DX - имя программы
    mov     bx, offset epb          ; ES:BX - блок параметров
    push    cs
    pop     es
    int     21h                     ; ЗАПУСК копии K+1
    push    cs                      ; EXEC портит регистры:
    pop     ds                      ; восстановим сегменты
    push    cs                      ; (COM: все сегменты = CS)
    pop     es
    jnc     dx_ok
    mov     err_code, ax            ; ошибка EXEC: 2/5/8/10/11
    mov     bx, offset exec_err_tbl
    call    map_err
    mov     err_text, ax
    call    start_line
    mov     msg_ptr, offset s_err_exec
    call    append_msg
    mov     ax, err_code
    mov     num_val, ax
    call    append_num
    mov     msg_ptr, offset s_close
    call    append_msg
    mov     ax, err_text
    mov     msg_ptr, ax
    call    append_msg
    call    print_line
    mov     exit_code, 2
dx_ok:
    ret

; ---------------------------------------------------------------------
; build_child_cmdline - командная строка для потомка: " N K+1".
;   Формат хвоста: [длина][текст][0Dh] - как в PSP:80h.
; ---------------------------------------------------------------------
build_child_cmdline:
    push    ax
    push    di
    push    cs
    pop     es
    mov     di, offset cmd_tail+1
    mov     al, ' '
    stosb
    mov     ax, total_n
    mov     num_val, ax
    call    append_num
    mov     al, ' '
    stosb
    mov     ax, cur_k
    inc     ax
    mov     num_val, ax
    call    append_num
    mov     ax, di
    sub     ax, offset cmd_tail+1
    mov     cmd_tail, al
    mov     byte ptr [di], 0Dh
    pop     di
    pop     ax
    ret

get_self_path:
    mov     ax, psp_seg
    mov     es, ax
    mov     ax, es:[2Ch]
    mov     es, ax
    or      ax, ax
    jz      gsp_fb
    xor     di, di
gsp_scan:
    cmp     byte ptr es:[di], 0
    jne     gsp_next
    cmp     byte ptr es:[di+1], 0
    je      gsp_found
gsp_next:
    inc     di
    jmp     gsp_scan
gsp_found:
    inc     di
    inc     di
    cmp     word ptr es:[di], 1
    jne     gsp_fb
    add     di, 2
    mov     si, di
    mov     di, offset self_path
    mov     cx, 127
gsp_copy:
    mov     al, es:[si]
    or      al, al
    jz      gsp_ok
    mov     [di], al
    inc     si
    inc     di
    loop    gsp_copy
    jmp     gsp_fb
gsp_ok:
    cmp     byte ptr self_path, 0
    je      gsp_fb
    ret
gsp_fb:
    mov     si, offset fallback_name
    mov     di, offset self_path
gsp_fb_c:
    mov     al, [si]
    or      al, al
    jz      gsp_fb_z
    mov     [di], al
    inc     si
    inc     di
    jmp     gsp_fb_c
gsp_fb_z:
    mov     byte ptr [di], 0
    call    start_line
    mov     msg_ptr, offset s_fallback
    call    append_msg
    call    print_line
    ret

; ---------------------------------------------------------------------
;   format: " N [K]".
;   ret: total_n (число запусков),
;        cur_k (номер текущей копии, по умолчанию 1).
;   err: exit_code=1 и CF=1.
; ---------------------------------------------------------------------
parse_args:
    mov     ax, psp_seg
    mov     es, ax
    mov     si, 81h
    call    skip_sp
    mov     al, es:[si]
    cmp     al, 0Dh
    je      pa_non
    call    get_num
    jc      pa_err
    cmp     ax, 1
    jb      pa_badn
    cmp     ax, 255
    ja      pa_badn
    mov     total_n, ax
    call    skip_sp
    mov     al, es:[si]
    cmp     al, 0Dh
    je      pa_kdef
    call    get_num
    jc      pa_err
    cmp     ax, 1
    jb      pa_badk
    mov     bx, total_n
    inc     bx
    cmp     ax, bx
    ja      pa_badk
    mov     cur_k, ax
    call    skip_sp
    mov     al, es:[si]
    cmp     al, 0Dh
    je      pa_ok
    mov     msg_ptr, offset s_err_extra
    jmp     pa_err
pa_kdef:
    mov     cur_k, 1
pa_ok:
    clc
    ret
pa_non:
    mov     msg_ptr, offset s_err_non
    jmp     pa_err
pa_badn:
    mov     msg_ptr, offset s_err_badn
    jmp     pa_err
pa_badk:
    mov     msg_ptr, offset s_err_badk
pa_err:
    mov     ax, msg_ptr
    mov     err_text, ax
    call    start_line
    mov     msg_ptr, offset s_err
    call    append_msg
    mov     ax, err_text
    mov     msg_ptr, ax
    call    append_msg
    call    print_line
    mov     exit_code, 1
    stc
    ret

; ---------------------------------------------------------------------
; get_num - читает десятичное число из [es:si] (максимум 3 цифры).
;   Выход: AX = число, CF=1 при ошибке (msg_ptr <- пояснение).
; ---------------------------------------------------------------------
get_num:
    xor     bx, bx
    xor     cx, cx
gn_l:
    mov     al, es:[si]
    sub     al, '0'
    jb      gn_done
    cmp     al, 9
    ja      gn_done
    inc     cx
    cmp     cx, 3
    ja      gn_long
    inc     si
    push    ax
    mov     ax, bx
    mov     dx, 10
    mul     dx
    mov     bx, ax
    pop     ax
    xor     ah, ah
    add     bx, ax
    jmp     gn_l
gn_done:
    jcxz    gn_none
    mov     ax, bx
    clc
    ret
gn_long:
    mov     msg_ptr, offset s_err_big
    stc
    ret
gn_none:
    mov     msg_ptr, offset s_err_nonum
    stc
    ret

skip_sp:
    mov     al, es:[si]
    cmp     al, ' '
    jne     sp_d
    inc     si
    jmp     skip_sp
sp_d:
    ret

; ---------------------------------------------------------------------
; ВЫВОД ПОЯСНЯЮЩИХ СТРОК. Строка собирается в line_buf (курсор ES:DI):
;   start_line - подготовить буфер; append_msg - добавить ASCIZ-строку
;   из msg_ptr; append_num - добавить десятичное число из num_val;
;   print_line - добавить CRLF+'$' и вывести строку (AH=09h).
; ---------------------------------------------------------------------
start_line:
    push    ax
    push    cs
    pop     es
    mov     di, offset line_buf
    pop     ax
    ret

append_msg:
    push    si
    push    ax
    mov     si, msg_ptr
am_l:
    mov     al, [si]
    or      al, al
    jz      am_d
    stosb
    inc     si
    jmp     am_l
am_d:
    pop     ax
    pop     si
    ret

append_num:
    push    ax
    push    bx
    push    cx
    push    dx
    mov     ax, num_val
    mov     bx, 10
    xor     cx, cx
an_d:
    xor     dx, dx
    div     bx
    push    dx
    inc     cx
    test    ax, ax
    jnz     an_d
an_o:
    pop     dx
    add     dl, '0'
    mov     al, dl
    stosb
    loop    an_o
    pop     dx
    pop     cx
    pop     bx
    pop     ax
    ret

print_line:
    mov     al, 0Dh
    stosb
    mov     al, 0Ah
    stosb
    mov     al, '$'
    stosb
    mov     dx, offset line_buf
    mov     ah, 09h
    int     21h
    ret

print_banner:
    call    start_line
    mov     msg_ptr, offset s_banner1
    call    append_msg
    mov     ax, total_n
    mov     num_val, ax
    call    append_num
    mov     msg_ptr, offset s_banner2
    call    append_msg
    mov     ax, total_n
    inc     ax
    mov     num_val, ax
    call    append_num
    mov     msg_ptr, offset s_banner3
    call    append_msg
    call    print_line
    ret

print_started:
    call    start_line
    mov     msg_ptr, offset s_copy
    call    append_msg
    mov     ax, cur_k
    mov     num_val, ax
    call    append_num
    mov     msg_ptr, offset s_of
    call    append_msg
    mov     ax, total_n
    inc     ax
    mov     num_val, ax
    call    append_num
    mov     msg_ptr, offset s_started
    call    append_msg
    call    print_line
    ret

print_finished:
    call    start_line
    mov     msg_ptr, offset s_copy
    call    append_msg
    mov     ax, cur_k
    mov     num_val, ax
    call    append_num
    mov     msg_ptr, offset s_of
    call    append_msg
    mov     ax, total_n
    inc     ax
    mov     num_val, ax
    call    append_num
    mov     msg_ptr, offset s_finished
    call    append_msg
    call    print_line
    ret

; ---------------------------------------------------------------------
; map_err - поиск пояснения по коду ошибки DOS.
;   Вход: AX = код, BX = таблица (слово-код, слово-адрес, ..., 0, 0).
;   Выход: AX = адрес пояснения.
; ---------------------------------------------------------------------
map_err:
    push    bx
me_l:
    cmp     word ptr [bx], 0
    je      me_miss
    cmp     ax, [bx]
    je      me_hit
    add     bx, 4
    jmp     me_l
me_hit:
    mov     ax, [bx+2]
    pop     bx
    ret
me_miss:
    mov     ax, offset s_err_unknown
    pop     bx
    ret


psp_seg         dw      0
total_n         dw      0
cur_k           dw      0
num_val         dw      0
msg_ptr         dw      0
err_code        dw      0
err_text        dw      0
exit_code       db      0

; EXEC (EPB) for 4Bh AL=00h:
epb             dw      0               ; +00h сегмент окружения (0 = тек.)
                dw      cmd_tail, 0     ; +02h адрес командной строки
                dw      005Ch, 0        ; +06h адрес первого FCB (PSP:5Ch)
                dw      006Ch, 0        ; +0Ah адрес второго FCB (PSP:6Ch)
                dw      0, 0            ; +0Eh SS:SP потомка (только AL=01)
                dw      0, 0            ; +12h CS:IP потомка (только AL=01)

cmd_tail        db      40 dup (0)      ; [длина][текст][0Dh] для потомка
self_path       db      128 dup (0)     ; путь к исполняемому файлу
line_buf        db      160 dup (0)     ; буфер поясняющей строки

fallback_name   db      "T1.COM", 0

s_banner1       db      "=== Variant 8: program launches itself ", 0
s_banner2       db      " times, total copies: ", 0
s_banner3       db      " ===", 0
s_copy          db      "Copy: ", 0
s_of            db      " from ", 0
s_started       db      " launched", 0
s_finished      db      " ended", 0
s_err           db      "Error: ", 0
s_close         db      "): ", 0
s_err_mem       db      "Memory resizing error (int 4Ah, code ", 0
s_err_exec      db      "Error launching another instance (int 4Bh, code ", 0
s_fallback      db      "Path to the program not found in the environment; using LAB7.COM from the current directory", 0
s_err_non       db      "parameter N is not specified (format: T1.COM N [K])", 0
s_err_badn      db      "N must be a number in the range [1; 255] (format: T1.COM N [K])", 0
s_err_badk      db      "the copy number K must be in the range [1; N+1]", 0
s_err_extra     db      "extra characters at the end of the command line", 0
s_err_big       db      "number too long (maximum 3 digits)", 0
s_err_nonum     db      "a number was expected", 0
s_err_unknown   db      "unknown error", 0

m_mem7          db      "memory management units are destroyed", 0
m_mem8          db      "not enough memory", 0
m_mem9          db      "invalid block segment address (ES)", 0
m_exec2         db      "file not found", 0
m_exec5         db      "access to the file is denied", 0
m_exec10        db      "incorrect environment", 0
m_exec11        db      "incorrect program format", 0

mem_err_tbl     dw      7, m_mem7
                dw      8, m_mem8
                dw      9, m_mem9
                dw      0, 0
exec_err_tbl    dw      2, m_exec2
                dw      5, m_exec5
                dw      8, m_mem8
                dw      10, m_exec10
                dw      11, m_exec11
                dw      0, 0

PROG_LEN        equ     $ - start       ; program length (.code + .data)

end start

; =====================================================================
; Лабораторная работа N7. Вариант 8.
; Тема: Загрузка и выполнение программ. Работа с памятью.
;
; ЗАДАНИЕ: написать программу, запускающую саму себя N раз
;          (N - число в диапазоне [1, 255]). При запуске и окончании
;          программы выдавать номер текущей копии.
;
; РЕШЕНИЕ: программа организует цепочку синхронных вызовов EXEC
;          (функция DOS 4Bh AL=00h): копия с номером K запускает копию
;          K+1 и ожидает её завершения. Число запусков N и номер текущей
;          копии K передаются в командной строке (N - параметр
;          пользователя, K - внутренний параметр цепочки).
;          Всего образуется N+1 копий с номерами 1..N+1; каждая копия
;          выводит свой номер при старте и при завершении.
;
; ВЫЗОВ:   LAB7.COM N [K]
;            N - число запусков самой себя (1..255);
;            K - номер текущей копии (по умолчанию 1).
;          Коды завершения: 0 - успех, 1 - ошибка командной строки,
;          2 - ошибка запуска (EXEC), 3 - ошибка усечения памяти.
;
; ИСПОЛЬЗОВАННЫЕ ФУНКЦИИ DOS (INT 21h):
;   4Ah  - изменить размер блока памяти (усечение своего блока);
;   4Bh AL=00h - ЗАГРУЗИТЬ И ВЫПОЛНИТЬ программу (EXEC);
;   09h  - вывод строки с '$'-окончанием;
;   4Ch  - завершение процесса с кодом возврата.
;
; ФОРМАТ:  COM-программа (tiny model). Сборка:
;            TASM: tasm /m9 LAB7_V8.ASM   и   tlink /t LAB7_V8.OBJ
;          Исходник в кодировке UTF-8; перед сборкой в DOS его следует
;          перекодировать в CP866, чтобы русские сообщения выводились
;          корректно (в комплекте есть файл LAB7_V8_CP866.ASM).
; =====================================================================

.model  tiny
.code
org 100h

STACK_SIZE      equ     200h
STACK_TOP       equ     PROG_LEN + 100h + STACK_SIZE
KEEP_PARAS      equ     (STACK_TOP shr 4) + 1 ; размер программы в параграфах

start:
    mov     psp_seg, cs     ; CS=DS=ES=SS=PSP
    mov     sp, STACK_TOP

; --- 1. Усечение блока памяти до размеров программы+стека.
    mov     ah, 4Ah         ; изменить размер блока памяти
    mov     bx, KEEP_PARAS  ; новый размер в 16-байтных параграфах
    int     21h             ; ES = сегмент блока = PSP = CS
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
; --- 2. Определение полного пути к себе (из блока окружения, PSP:2Ch).
    call    get_self_path   ; self_path <- путь к программе

; --- 3. Разбор командной строки своего PSP (80h): N [K]
    call    parse_args      ; -> total_n, cur_k
    jc      do_exit         ; ошибка разбора уже напечатана

; --- 4. Пояснительные строки о старте
    cmp     cur_k, 1
    jne     no_banner
    call    print_banner
no_banner:
    call    print_started   ; "Копия K из M запущена"

; --- 5. Запуск следующей копии, пока номер текущей копии K <= N
    mov     ax, cur_k
    cmp     ax, total_n
    ja      no_exec         ; K > N - эта копия никого не запускает
    call    do_exec         ; EXEC: загрузить и выполнить себя
no_exec:
; --- 6. Пояснительная строка об окончании
    call    print_finished  ; "Копия K из M завершена"
do_exit:
    mov     al, exit_code
    mov     ah, 4Ch         ; завершить процесс с кодом AL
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
    mov     ax, total_n     ; первое число - N
    mov     num_val, ax
    call    append_num
    mov     al, ' '
    stosb
    mov     ax, cur_k
    inc     ax              ; второе число - номер K+1
    mov     num_val, ax
    call    append_num
    mov     ax, di
    sub     ax, offset cmd_tail+1
    mov     cmd_tail, al    ; длина командной строки
    mov     byte ptr [di], 0Dh      ; CR - конец строки
    pop     di
    pop     ax
    ret

get_self_path:
    mov     ax, psp_seg
    mov     es, ax
    mov     ax, es:[2Ch]    ; сегмент блока окружения
    mov     es, ax
    or      ax, ax          ; окружение есть?
    jz      gsp_fb
    xor     di, di
gsp_scan: ; ищем конец списка переменных (00 00)
    cmp     byte ptr es:[di], 0
    jne     gsp_next
    cmp     byte ptr es:[di+1], 0
    je      gsp_found
gsp_next:
    inc     di
    jmp     gsp_scan
gsp_found:
    inc     di              ; второй 00h
    inc     di              ; слово-счётчик записей
    cmp     word ptr es:[di], 1
    jne     gsp_fb
    add     di, 2           ; ES:DI - путь к программе (ASCIZ)
    mov     si, di
    mov     di, offset self_path
    mov     cx, 127         ; ограничение длины пути
gsp_copy:
    mov     al, es:[si]
    or      al, al
    jz      gsp_ok
    mov     [di], al
    inc     si
    inc     di
    loop    gsp_copy
    jmp     gsp_fb          ; путь длиннее буфера
gsp_ok:
    cmp     byte ptr self_path, 0
    je      gsp_fb
    ret
gsp_fb:                                 ; путь не найден - имя по умолчанию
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
    mov     si, 81h         ; начало хвоста командной строки
    call    skip_sp
    mov     al, es:[si]
    cmp     al, 0Dh         ; командная строка пуста?
    je      pa_non
    call    get_num         ; число N
    jc      pa_err
    cmp     ax, 1           ; проверка диапазона N: 1..255
    jb      pa_badn
    cmp     ax, 255
    ja      pa_badn
    mov     total_n, ax
    call    skip_sp
    mov     al, es:[si]
    cmp     al, 0Dh         ; второй параметр отсутствует?
    je      pa_kdef
    call    get_num         ; число K
    jc      pa_err
    cmp     ax, 1
    jb      pa_badk
    mov     bx, total_n
    inc     bx              ; допустимые номера копий: 1..N+1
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
    mov     cur_k, 1        ; номер копии не задан - это копия 1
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
    jb      gn_done         ; не цифра (пробел, CR, ...)
    cmp     al, 9
    ja      gn_done
    inc     cx
    cmp     cx, 3
    ja      gn_long
    inc     si
    push    ax
    mov     ax, bx          ; bx = bx*10 + цифра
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

; skip_sp - пропускает пробелы в [es:si]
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

append_msg:                             ; добавить строку [msg_ptr]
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

append_num:                             ; добавить десятичное [num_val]
    push    ax
    push    bx
    push    cx
    push    dx
    mov     ax, num_val
    mov     bx, 10
    xor     cx, cx
an_d:
    xor     dx, dx
    div     bx              ; AX = частное, DX = остаток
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

print_line:                             ; CRLF, '$', вывод (AH=09h)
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

print_banner:                           ; "=== ... ===" (только копия 1)
    call    start_line
    mov     msg_ptr, offset s_banner1
    call    append_msg
    mov     ax, total_n
    mov     num_val, ax
    call    append_num
    mov     msg_ptr, offset s_banner2
    call    append_msg
    mov     ax, total_n
    inc     ax              ; всего копий N+1
    mov     num_val, ax
    call    append_num
    mov     msg_ptr, offset s_banner3
    call    append_msg
    call    print_line
    ret

print_started:                          ; "Копия K из M запущена"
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

print_finished:                         ; "Копия K из M завершена"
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


psp_seg         dw      0               ; сегмент PSP текущей копии
total_n         dw      0               ; N - число запусков самой себя
cur_k           dw      0               ; номер текущей копии
num_val         dw      0               ; число для append_num
msg_ptr         dw      0               ; строка для append_msg
err_code        dw      0               ; код ошибки DOS
err_text        dw      0               ; адрес пояснения ошибки
exit_code       db      0               ; код завершения процесса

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

fallback_name   db      "LAB7.COM", 0   ; имя по умолчанию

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
s_err_non       db      "parameter N is not specified (format: LAB7.COM N [K])", 0
s_err_badn      db      "N must be a number in the range 1–255 (format: LAB7.COM N [K])", 0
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

PROG_LEN        equ     $ - start       ; progrma length (.code + .data)

end start

.intel_syntax noprefix

.equ SYS_WRITE,         1
.equ SYS_STAT,          4
.equ SYS_RENAME,        82
.equ SYS_MKDIR,         83
.equ SYS_EXIT,          60
.equ SYS_CLOCK_GETTIME, 228
.equ CLOCK_REALTIME,    0
.equ STDOUT,            1
.equ STDERR,            2
.equ EEXIST,            17
.equ DIR_MODE,          0755
.equ PATH_MAX,          4096
.equ STAT_SIZE,         144

.section .text
.global _start

# ── primitives ───────────────────────────────────────────────────────────────

write_str:              # (rdi=fd, rsi=ptr, rdx=len)
    mov eax, SYS_WRITE
    syscall
    ret

strlen:                 # (rdi=ptr) -> rax=len  [rdi unchanged]
    xor eax, eax
.strlen_loop:
    cmp byte ptr [rdi + rax], 0
    je  .strlen_done
    inc eax
    jmp .strlen_loop
.strlen_done:
    ret

write_cstr:             # (rdi=fd, rsi=cstr)
    push rdi
    mov rdi, rsi
    call strlen
    pop rdi
    mov rdx, rax
    call write_str
    ret

memcmp:                 # (rdi=a, rsi=b, rdx=n) -> rax=0 if equal [modifies rdi,rsi,rdx]
    xor eax, eax
.memcmp_loop:
    test rdx, rdx
    jz .memcmp_done
    movzx ecx, byte ptr [rdi]
    movzx r8d, byte ptr [rsi]
    sub ecx, r8d
    jnz .memcmp_neq
    inc rdi
    inc rsi
    dec rdx
    jmp .memcmp_loop
.memcmp_neq:
    mov eax, ecx
.memcmp_done:
    ret

streq:                  # (rdi=a, rsi=b) -> rax=1 if equal, 0 if not
.streq_loop:
    movzx ecx, byte ptr [rdi]
    movzx edx, byte ptr [rsi]
    cmp cl, dl
    jne .streq_ne
    test cl, cl
    jz  .streq_eq
    inc rdi
    inc rsi
    jmp .streq_loop
.streq_eq:
    mov eax, 1
    ret
.streq_ne:
    xor eax, eax
    ret

strcpy_append:          # (rdi=dst, rsi=src) -> rax=ptr-to-new-null [appends src onto dst]
.sca_loop:
    movzx eax, byte ptr [rsi]
    mov [rdi], al
    inc rdi
    inc rsi
    test al, al
    jnz .sca_loop
    lea rax, [rdi - 1]
    ret

# uint_to_str(rdi=buf, rsi=n) — write decimal of n into buf, null-terminate; no return value
uint_to_str:
    push rbx
    push r12

    mov rbx, rdi
    mov r12, rsi

    test r12, r12
    jnz .uts_nonzero
    mov byte ptr [rbx],   '0'
    mov byte ptr [rbx+1], 0
    pop r12
    pop rbx
    ret

.uts_nonzero:
    # write digits right-to-left into a 22-byte stack temp then copy forward
    sub rsp, 22
    lea r8, [rsp + 21]
    mov byte ptr [r8], 0
    mov rax, r12
.uts_digit_loop:
    xor rdx, rdx
    mov rcx, 10
    div rcx
    add dl, '0'
    dec r8
    mov [r8], dl
    test rax, rax
    jnz .uts_digit_loop

    # copy from r8 to rbx
    xor ecx, ecx
.uts_copy:
    movzx eax, byte ptr [r8 + rcx]
    mov [rbx + rcx], al
    test al, al
    jz .uts_copy_done
    inc ecx
    jmp .uts_copy
.uts_copy_done:
    add rsp, 22
    pop r12
    pop rbx
    ret

# ── higher-level helpers ──────────────────────────────────────────────────────

getenv:                 # (rdi=name) -> rax=value-ptr or NULL
    push rbx
    push r12
    push r13

    mov r12, rdi
    mov r13, [rip + envp]

    mov rdi, r12
    call strlen
    mov rbx, rax

.getenv_loop:
    mov rdi, [r13]
    test rdi, rdi
    jz .getenv_notfound

    push rdi
    mov rsi, r12
    mov rdx, rbx
    call memcmp
    pop rdi

    test rax, rax
    jnz .getenv_next

    movzx eax, byte ptr [rdi + rbx]
    cmp al, '='
    jne .getenv_next

    lea rax, [rdi + rbx + 1]
    jmp .getenv_done

.getenv_next:
    add r13, 8
    jmp .getenv_loop

.getenv_notfound:
    xor eax, eax

.getenv_done:
    pop r13
    pop r12
    pop rbx
    ret

get_date_str:           # fills date_buf with "YYYY-MM-DD\0"
    push rbx
    push r12
    push r13

    mov eax, SYS_CLOCK_GETTIME
    mov edi, CLOCK_REALTIME
    lea rsi, [rip + ts]
    syscall

    mov rax, [rip + ts]
    xor rdx, rdx
    mov rcx, 86400
    div rcx             # rax = days since epoch

    add rax, 719468     # shift to civil epoch (Mar 1, year 0)

    mov rcx, rax
    sar rcx, 63
    and rcx, 146096
    add rax, rcx
    xor rdx, rdx
    mov rcx, 146097
    div rcx             # rax=era, rdx=doe
    mov rbx, rax
    mov r12, rdx

    mov rax, r12
    xor rdx, rdx
    mov rcx, 1460
    div rcx
    mov r13, rax        # r13 accumulates yoe correction

    mov rax, r12
    xor rdx, rdx
    mov rcx, 36524
    div rcx
    add r13, rax

    mov rax, r12
    xor rdx, rdx
    mov rcx, 146096
    div rcx
    sub r13, rax

    mov rax, r12
    sub rax, r13
    xor rdx, rdx
    mov rcx, 365
    div rcx             # rax=yoe, rdx=doy
    mov r13, rax
    push rdx            # save doy

    imul rbx, 400
    add r13, rbx        # r13 = civil year (March-based)

    pop rax             # rax = doy
    imul rax, 5
    add rax, 2
    xor rdx, rdx
    mov rcx, 153
    div rcx             # rax=mp, rdx=remainder
    push rax            # save mp

    mov rax, rdx
    xor rdx, rdx
    mov rcx, 5
    div rcx
    inc rax
    mov r12, rax        # r12 = day

    pop rax             # rax = mp
    cmp rax, 10
    jl .gds_m_add
    sub rax, 9
    jmp .gds_m_done
.gds_m_add:
    add rax, 3
.gds_m_done:
    cmp rax, 2
    jg .gds_y_ok
    inc r13
.gds_y_ok:
    push rax            # save month

    lea rbx, [rip + date_buf]

    mov rax, r13        # year
    xor rdx, rdx
    mov rcx, 1000
    div rcx
    add al, '0'
    mov [rbx], al
    mov rax, rdx
    xor rdx, rdx
    mov rcx, 100
    div rcx
    add al, '0'
    mov [rbx+1], al
    mov rax, rdx
    xor rdx, rdx
    mov rcx, 10
    div rcx
    add al, '0'
    mov [rbx+2], al
    add dl, '0'
    mov [rbx+3], dl
    mov byte ptr [rbx+4], '-'

    pop rax             # month
    xor rdx, rdx
    mov rcx, 10
    div rcx
    add al, '0'
    mov [rbx+5], al
    add dl, '0'
    mov [rbx+6], dl
    mov byte ptr [rbx+7], '-'

    mov rax, r12        # day
    xor rdx, rdx
    mov rcx, 10
    div rcx
    add al, '0'
    mov [rbx+8], al
    add dl, '0'
    mov [rbx+9], dl
    mov byte ptr [rbx+10], 0

    pop r13
    pop r12
    pop rbx
    ret

build_trash_dir:        # (rdi=home) — fills trash_dir_buf with "$home/trash/YYYY-MM-DD\0"
    push rbx
    mov rbx, rdi

    lea rdi, [rip + trash_dir_buf]
    mov rsi, rbx
    call strcpy_append

    mov rdi, rax
    lea rsi, [rip + slash_trash_slash]
    call strcpy_append

    mov rdi, rax
    lea rsi, [rip + date_buf]
    call strcpy_append

    pop rbx
    ret

mkdir_p:                # (rdi=path) -> rax=0 ok, negative errno on fail
    push rbx
    push r12

    lea rbx, [rip + mkdir_p_buf]
    mov r12, rdi

    mov rsi, r12        # copy path into mutable buf
    mov rdi, rbx
.mkp_copy:
    movzx eax, byte ptr [rsi]
    mov [rdi], al
    inc rsi
    inc rdi
    test al, al
    jnz .mkp_copy

    lea rdi, [rbx + 1]  # skip leading '/'
.mkp_scan:
    movzx eax, byte ptr [rdi]
    test al, al
    jz .mkp_final

    cmp al, '/'
    jne .mkp_next_char

    mov byte ptr [rdi], 0
    push rdi

    mov eax, SYS_MKDIR
    mov rdi, rbx
    mov esi, DIR_MODE
    syscall

    pop rdi
    mov byte ptr [rdi], '/'

    cmp rax, -EEXIST
    je .mkp_next_char
    test rax, rax
    js .mkp_err

.mkp_next_char:
    inc rdi
    jmp .mkp_scan

.mkp_final:
    mov eax, SYS_MKDIR
    mov rdi, rbx
    mov esi, DIR_MODE
    syscall

    cmp rax, -EEXIST
    je .mkp_ok
    test rax, rax
    js .mkp_err

.mkp_ok:
    xor eax, eax
    pop r12
    pop rbx
    ret

.mkp_err:
    pop r12
    pop rbx
    ret

path_exists:            # (rdi=path) -> rax=1 exists, 0 not found
    sub rsp, STAT_SIZE + 8  # +8 for 16-byte alignment
    mov eax, SYS_STAT
    mov rsi, rsp
    syscall
    add rsp, STAT_SIZE + 8
    test rax, rax
    setz al
    movzx eax, al
    ret

# basename_ptr(rdi=path) -> rax=ptr to basename within path
basename_ptr:
    mov rax, rdi
    xor ecx, ecx
.bp_scan:
    movzx edx, byte ptr [rdi + rcx]
    test dl, dl
    jz .bp_done
    cmp dl, '/'
    jne .bp_next
    lea rax, [rdi + rcx + 1]   # candidate: char after '/'
.bp_next:
    inc rcx
    jmp .bp_scan
.bp_done:
    ret

# build_dest(rdi=basename, rsi=count) — fills dest_path_buf
# count=0 → "trash_dir/basename", count>0 → "trash_dir/basename_N"
build_dest:
    push rbx
    push r12
    push r13

    mov rbx, rdi            # basename
    mov r12, rsi            # count

    lea rdi, [rip + dest_path_buf]
    lea rsi, [rip + trash_dir_buf]
    call strcpy_append      # append trash_dir; rax -> new null

    mov rdi, rax
    mov byte ptr [rdi], '/'
    inc rdi                 # append '/'

    mov rsi, rbx
    call strcpy_append      # append basename; rax -> new null

    test r12, r12
    jz .bd_done

    mov rdi, rax
    mov byte ptr [rdi], '_'
    inc rdi

    mov rsi, r12
    call uint_to_str        # append _N suffix

.bd_done:
    pop r13
    pop r12
    pop rbx
    ret

# ── entry point ───────────────────────────────────────────────────────────────

_start:
    mov r12, [rsp]          # r12 = argc
    lea r13, [rsp + 8]      # r13 = &argv[0]

    lea rax, [r13 + r12*8 + 8]
    mov [rip + envp], rax

    # No args: usage on stderr, exit 1
    cmp r12, 1
    jne .check_help
    mov edi, STDERR
    lea rsi, [rip + usage_msg]
    call write_cstr
    mov eax, SYS_EXIT
    mov edi, 1
    syscall

.check_help:
    # --help: usage on stdout, exit 0
    mov rdi, [r13 + 8]      # argv[1]
    lea rsi, [rip + help_flag]
    call streq
    test rax, rax
    jz .proceed
    mov edi, STDOUT
    lea rsi, [rip + usage_msg]
    call write_cstr
    mov eax, SYS_EXIT
    xor edi, edi
    syscall

.proceed:
    call get_date_str

    lea rdi, [rip + home_key]
    call getenv
    test rax, rax
    jz .fatal_no_home

    mov rdi, rax
    call build_trash_dir

    lea rdi, [rip + trash_dir_buf]
    call mkdir_p
    test rax, rax
    jnz .fatal_mkdir

    # Process argv[1..]
    xor r14d, r14d          # r14 = error_count
    mov r15d, 1             # r15 = i (start at 1 to skip argv[0])

.path_loop:
    cmp r15, r12
    jge .path_loop_done

    mov rbx, [r13 + r15*8] # rbx = path string

    # Check path exists
    mov rdi, rbx
    call path_exists
    test rax, rax
    jnz .path_exists_ok

    # Log "No file at <path>"
    mov edi, STDERR
    lea rsi, [rip + msg_no_file]
    call write_cstr
    mov edi, STDERR
    mov rsi, rbx
    call write_cstr
    lea rsi, [rip + newline]
    mov edi, STDERR
    mov edx, 1
    call write_str

    inc r14d
    inc r15d
    jmp .path_loop

.path_exists_ok:
    # Get basename
    mov rdi, rbx
    call basename_ptr
    mov rbp, rax            # rbp = basename ptr

    # Find unique dest (try count=0,1,2,...)
    xor r9d, r9d            # r9 = dedup counter
.find_dest:
    mov rdi, rbp
    mov rsi, r9
    call build_dest

    lea rdi, [rip + dest_path_buf]
    call path_exists
    test rax, rax
    jz .dest_found          # dest doesn't exist → use it
    inc r9d
    jmp .find_dest

.dest_found:
    # rename(path, dest)
    mov eax, SYS_RENAME
    mov rdi, rbx
    lea rsi, [rip + dest_path_buf]
    syscall
    test rax, rax
    jnz .rename_err

    # Log "Done: <path> → <dest>"
    mov edi, STDERR
    lea rsi, [rip + msg_done]
    call write_cstr
    mov edi, STDERR
    mov rsi, rbx
    call write_cstr
    mov edi, STDERR
    lea rsi, [rip + arrow]
    call write_cstr
    mov edi, STDERR
    lea rsi, [rip + dest_path_buf]
    call write_cstr
    lea rsi, [rip + newline]
    mov edi, STDERR
    mov edx, 1
    call write_str

    inc r15d
    jmp .path_loop

.rename_err:
    inc r14d
    inc r15d
    jmp .path_loop

.path_loop_done:
    test r14d, r14d
    jz .exit_ok

    # "Failed to remove N of M paths\n"
    mov edi, STDERR
    lea rsi, [rip + msg_failed_pre]
    call write_cstr

    lea rdi, [rip + num_buf]
    mov rsi, r14
    call uint_to_str
    mov edi, STDERR
    lea rsi, [rip + num_buf]
    call write_cstr

    mov edi, STDERR
    lea rsi, [rip + msg_failed_of]
    call write_cstr

    mov rax, r12
    dec rax                 # argc - 1 = number of paths given
    lea rdi, [rip + num_buf]
    mov rsi, rax
    call uint_to_str
    mov edi, STDERR
    lea rsi, [rip + num_buf]
    call write_cstr

    mov edi, STDERR
    lea rsi, [rip + msg_failed_suf]
    call write_cstr

    mov eax, SYS_EXIT
    mov edi, 1
    syscall

.exit_ok:
    mov eax, SYS_EXIT
    xor edi, edi
    syscall

.fatal_no_home:
.fatal_mkdir:
    mov eax, SYS_EXIT
    mov edi, 1
    syscall

.section .data
envp: .quad 0
ts:   .quad 0, 0

.section .bss
date_buf:      .space 11
trash_dir_buf: .space PATH_MAX
dest_path_buf: .space PATH_MAX
mkdir_p_buf:   .space PATH_MAX
num_buf:       .space 24

.section .rodata
newline:          .byte 10
usage_msg:        .asciz "Usage: rem <path>...\nSafe delete: moves paths to $HOME/trash/YYYY-MM-DD/\n"
help_flag:        .asciz "--help"
home_key:         .asciz "HOME"
slash_trash_slash:.asciz "/trash/"
msg_no_file:      .asciz "No file at "
msg_done:         .asciz "Done: "
arrow:            .asciz " \xe2\x86\x92 "
msg_failed_pre:   .asciz "Failed to remove "
msg_failed_of:    .asciz " of "
msg_failed_suf:   .asciz " paths\n"

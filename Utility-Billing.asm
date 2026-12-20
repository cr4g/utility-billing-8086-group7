;==============================================================================
; UTILITY (WATER / ELECTRIC) METER READING & BILLING SYSTEM
; Target : emu8086 (Intel 8086, 16-bit, .EXE)
;
; REGISTER CONVENTION (used by every subroutine)
;   SI = record index 0..9        -> offset for BYTE arrays  (index * 1)
;   DI = record index * 2         -> offset for WORD arrays  (index * 2)
;   BX = record index * 20        -> offset for CONS_NAMES   (index * 20)
;   AX = number going in / result coming out
;   DX = address of the string to print, or high word of a MUL / DIV
;   CF = result flag of a subroutine (0 = OK / found, 1 = error / not found)
;==============================================================================

.MODEL SMALL
.STACK 100H

MAX_CONS   EQU 10               ; number of consumer slots
NAME_SIZE  EQU 20               ; bytes per name (19 characters + '$')
SYS_CHARGE EQU 150              ; system loss / environmental flat fee

.DATA
;---------------------------- CONSUMER RECORDS --------------------------------
METER_IDS       DW 10 DUP(0)    ; 0 = empty slot
CONS_NAMES      DB 200 DUP('$') ; 10 records x 20 bytes
CONN_TYPE       DB 10 DUP(0)    ; 1 = Residential, 2 = Commercial
PREV_READING    DW 10 DUP(0)    ; last recorded meter reading
LAST_USAGE      DW 10 DUP(0)    ; consumption of the latest billing cycle
CONS_BILL       DW 10 DUP(0)    ; current bill amount
BILL_STATUS     DB 10 DUP(0)    ; 0 = Unpaid / No Bill, 1 = Paid
TOTAL_COLLECTED DW 0            ; total cash collected

;---------------------------- WORKING VARIABLES -------------------------------
V_ID       DW 0                 ; meter ID being registered
V_TYPE     DB 0                 ; connection type being registered
V_CURR     DW 0                 ; current meter reading
V_USAGE    DW 0                 ; current reading - previous reading
V_RATE     DW 0                 ; 12, 15 or 20 per unit
V_BASIC    DW 0                 ; usage * rate
V_SYS      DW 0                 ; 150, or 0 when usage is 0
V_DISC     DW 0                 ; lifeline discount
V_TOTAL    DW 0                 ; total bill payable
V_COUNT    DW 0                 ; number of active consumers
UNPAID_LO  DW 0                 ; total receivables, low word
UNPAID_HI  DW 0                 ; total receivables, high word

;------------- INPUT BUFFERS (INT 21H, AH = 0AH: max, length, text) -----------
NUM_MAX    DB 6                 ; 5 digits + ENTER
NUM_LEN    DB 0
NUM_TXT    DB 6 DUP(0)
NAM_MAX    DB 20                ; 19 characters + ENTER
NAM_LEN    DB 0
NAM_TXT    DB 20 DUP(0)

;---------------------------------- TEXT --------------------------------------
NEWLINE    DB 13,10,'$'
LINE_EQ    DB 39 DUP('=')
           DB 13,10,'$'
LINE_DS    DB 39 DUP('-')
           DB 13,10,'$'
WIDE_EQ    DB 60 DUP('=')
           DB 13,10,'$'
WIDE_DS    DB 60 DUP('-')
           DB 13,10,'$'

M_TITLE    DB '   8086 UTILITY METER & BILLING SYSTEM',13,10,'$'
M_ITEMS    DB ' [1] Register Consumer Meter Account',13,10
           DB ' [2] Record Meter Reading & Bill',13,10
           DB ' [3] Record Bill Payment (Cashier)',13,10
           DB ' [4] Search Consumer Statement',13,10
           DB ' [5] View Master Billing Summary',13,10
           DB ' [6] Exit Program',13,10,'$'
M_CHOICE   DB ' Enter Choice: $'
M_PAUSE    DB 13,10,' Press any key to return to the menu...$'
M_BYE      DB 13,10,' Thank you. Program terminated.',13,10,'$'

P_ID       DB ' Enter Meter ID (1001-9999): $'
P_NAME     DB ' Enter Consumer Name (Max 19 chars): $'
P_TYPE     DB ' Select Connection [1-Residential, 2-Commercial]: $'
P_INIT     DB ' Enter Initial Meter Reading (0-5000): $'
P_CURR     DB ' Enter Current Meter Reading (0-9999): $'
P_CASH     DB ' Enter Cash Tendered: $'
P_REPL1    DB ' [WARNING] This account has an unpaid bill of $'
P_REPL2    DB '.',13,10,' Replace it? [1-Yes, 2-No]: $'

S_CONS     DB ' Consumer: $'
S_TYPE     DB ' | Type: $'
S_PREV     DB ' | Prev Reading: $'
S_DUE      DB ' | Amount Due: $'
S_RES      DB 'Residential$'
S_COM      DB 'Commercial$'
S_RES3     DB 'Res$'
S_COM3     DB 'Com$'
S_PAID     DB 'PAID$'
S_UNPAID   DB 'UNPAID$'
S_NOBILL   DB 'NO BILL$'
S_ARROW    DB ' -> $'
S_OPEN     DB ' ($'
S_UNITS    DB ' units$'
S_TIMES    DB ' x $'
S_CLOSE    DB ')$'
S_LIFE     DB '(25% Lifeline)$'
S_BUNPAID  DB '[UNPAID]$'
S_BNOBILL  DB '[NO BILL]$'

T_BILL     DB '       UTILITY BILLING STATEMENT',13,10,'$'
T_STMT     DB '      CONSUMER STATEMENT OF ACCOUNT',13,10,'$'
L_ID       DB ' Meter ID        : $'
L_NAME     DB ' Consumer Name   : $'
L_TYPE     DB ' Connection Type : $'
L_READ     DB ' Meter Reading   : $'
L_BASIC    DB ' Basic Charge    : $'
L_SYS      DB ' System Charge   : $'
L_DISC     DB ' Lifeline Disc.  : $'
L_TOTAL    DB ' TOTAL AMOUNT DUE: $'
L_LATEST   DB ' Latest Reading  : $'
L_USAGE    DB ' Last Usage      : $'
L_CBILL    DB ' Current Bill    : $'
L_STATUS   DB ' Payment Status  : $'
L_CHANGE   DB ' CHANGE DUE: $'

T_MASTER   DB '              MASTER UTILITY COLLECTION SUMMARY',13,10,'$'
T_HEAD     DB ' ID     CONSUMER NAME        TYPE    USAGE   BILL     STATUS'
           DB 13,10,'$'
L_ACTIVE   DB ' Total Active Consumers    : $'
L_UNPAID   DB ' Total Unpaid Receivables  : $'
L_CASH     DB ' TOTAL CASH COLLECTED      : $'

OK_REG1    DB ' [OK] Consumer Meter Account $'
OK_REG2    DB ' registered.',13,10,'$'
OK_BILL    DB ' [OK] Bill generated. Previous reading updated to $'
OK_PAY1    DB ' [OK] Payment settled. Account $'
OK_PAY2    DB ' marked as PAID.',13,10,'$'

E_CHOICE   DB ' [ERROR] Invalid choice. Enter 1 to 6.',13,10,'$'
E_FULL     DB ' [ERROR] Storage is full (10 accounts).',13,10,'$'
E_ID       DB ' [ERROR] Meter ID must be a number from 1001 to 9999.',13,10,'$'
E_DUP      DB ' [ERROR] Meter ID already exists.',13,10,'$'
E_NAME     DB ' [ERROR] Invalid name (blank, or contains a $'
E_NAME2    DB ' sign).',13,10,'$'
E_TYPE     DB ' [ERROR] Connection type must be 1 or 2.',13,10,'$'
E_INIT     DB ' [ERROR] Initial reading must be from 0 to 5000.',13,10,'$'
E_CURR     DB ' [ERROR] Current reading must be from 0 to 9999.',13,10,'$'
E_NOTF     DB ' [ERROR] Meter ID not found.',13,10,'$'
E_BACK     DB ' [ERROR] Rejected: current reading is below previous reading.'
           DB 13,10,'$'
E_OVER     DB ' [ERROR] Rejected: bill exceeds 65535 (16-bit overflow).'
           DB 13,10,'$'
E_KEEP     DB ' [INFO] Reading cancelled. Existing bill kept.',13,10,'$'
E_PAID     DB ' [ERROR] This bill is already PAID.',13,10,'$'
E_NOBILL   DB ' [ERROR] No reading has been billed yet.',13,10,'$'
E_CASH     DB ' [ERROR] Invalid cash amount (0-65535).',13,10,'$'
E_SHORT    DB ' [ERROR] Insufficient cash. Payment rejected.',13,10,'$'
E_TOTAL    DB ' [ERROR] Total collected would exceed 65535.',13,10,'$'
E_EMPTY    DB ' No registered consumers.',13,10,'$'

.CODE
;==============================================================================
; MAIN - displays the menu and calls the chosen module until 6 is entered
;==============================================================================
MAIN PROC
    MOV AX, @DATA
    MOV DS, AX                  ; DS must point to our data segment

MENU_LOOP:
    CALL CLEAR_SCREEN
    LEA DX, LINE_EQ
    CALL PUTS
    LEA DX, M_TITLE
    CALL PUTS
    LEA DX, LINE_EQ
    CALL PUTS
    LEA DX, M_ITEMS
    CALL PUTS
    LEA DX, LINE_DS
    CALL PUTS
    LEA DX, M_CHOICE
    CALL PUTS
    CALL READ_NUM               ; AX = choice, CF = 1 if not a number
    JC  MENU_BAD

    CMP AX, 1
    JNE MENU_2
    CALL REGISTER_CONSUMER
    JMP MENU_PAUSE
MENU_2:
    CMP AX, 2
    JNE MENU_3
    CALL RECORD_READING
    JMP MENU_PAUSE
MENU_3:
    CMP AX, 3
    JNE MENU_4
    CALL RECORD_PAYMENT
    JMP MENU_PAUSE
MENU_4:
    CMP AX, 4
    JNE MENU_5
    CALL SEARCH_STATEMENT
    JMP MENU_PAUSE
MENU_5:
    CMP AX, 5
    JNE MENU_6
    CALL MASTER_SUMMARY
    JMP MENU_PAUSE
MENU_6:
    CMP AX, 6
    JE  MENU_EXIT
MENU_BAD:
    LEA DX, E_CHOICE
    CALL PUTS

MENU_PAUSE:
    LEA DX, M_PAUSE
    CALL PUTS
    MOV AH, 00H                 ; BIOS: wait for one key
    INT 16H
    JMP MENU_LOOP

MENU_EXIT:
    LEA DX, M_BYE
    CALL PUTS
    MOV AX, 4C00H               ; return control to DOS
    INT 21H
MAIN ENDP

;==============================================================================
; [1] REGISTER_CONSUMER
; All inputs are validated first. The arrays are written only at the end, so a
; rejected entry never leaves a half-filled record.
;==============================================================================
REGISTER_CONSUMER PROC
    CALL PRINT_NL
    MOV AX, 0                   ; an ID of 0 marks an empty slot
    CALL FIND_METER
    JNC REG_ASK_ID
    LEA DX, E_FULL
    JMP REG_FAIL

REG_ASK_ID:
    CALL READ_METER_ID          ; AX = valid ID, or CF = 1
    JNC REG_CHECK_DUP
    LEA DX, E_ID
    JMP REG_FAIL

REG_CHECK_DUP:
    MOV V_ID, AX
    CALL FIND_METER             ; CF = 1 means not found = not a duplicate
    JC  REG_ASK_NAME
    LEA DX, E_DUP
    JMP REG_FAIL

REG_ASK_NAME:
    LEA DX, P_NAME
    CALL PUTS
    CALL READ_NAME              ; DOS stops the typing at 19 characters
    JNC REG_ASK_TYPE
    LEA DX, E_NAME
    CALL PUTS
    MOV DL, '$'                 ; AH = 09H cannot print '$', so use PUTC
    CALL PUTC
    LEA DX, E_NAME2
    JMP REG_FAIL

REG_ASK_TYPE:
    LEA DX, P_TYPE
    CALL PUTS
    CALL READ_NUM
    JC  REG_BAD_TYPE
    CMP AX, 1
    JB  REG_BAD_TYPE
    CMP AX, 2
    JA  REG_BAD_TYPE
    MOV V_TYPE, AL

    LEA DX, P_INIT
    CALL PUTS
    CALL READ_NUM
    JC  REG_BAD_INIT
    CMP AX, 5000
    JA  REG_BAD_INIT

    ;--- everything is valid: store the record in the first empty slot ---
    PUSH AX                     ; keep the initial reading
    MOV AX, 0
    CALL FIND_METER             ; SI = empty slot, DI = SI * 2
    POP AX
    MOV PREV_READING[DI], AX
    MOV AX, V_ID
    MOV METER_IDS[DI], AX
    MOV AL, V_TYPE
    MOV CONN_TYPE[SI], AL
    MOV LAST_USAGE[DI], 0
    MOV CONS_BILL[DI], 0
    MOV BILL_STATUS[SI], 0
    CALL STORE_NAME

    LEA DX, OK_REG1
    CALL PUTS
    MOV AX, V_ID
    CALL PRINT_NUM
    LEA DX, OK_REG2
    CALL PUTS
    RET

REG_BAD_TYPE:
    LEA DX, E_TYPE
    JMP REG_FAIL
REG_BAD_INIT:
    LEA DX, E_INIT
REG_FAIL:
    CALL PUTS                   ; DX = error message
    RET
REGISTER_CONSUMER ENDP

;==============================================================================
; [2] RECORD_READING - validates the reading, computes and stores the bill
;==============================================================================
RECORD_READING PROC
    CALL PRINT_NL
    CALL ASK_AND_FIND           ; SI / DI = record, CF = 1 if not found
    JNC RR_FOUND
    RET

RR_FOUND:
    LEA DX, S_CONS
    CALL PUTS
    CALL PRINT_NAME
    LEA DX, S_TYPE
    CALL PUTS
    CALL PRINT_TYPE
    LEA DX, S_PREV
    CALL PUTS
    MOV AX, PREV_READING[DI]
    CALL PRINT_NUM
    CALL PRINT_NL

    LEA DX, P_CURR
    CALL PUTS
    CALL READ_NUM
    JC  RR_BAD_CURR
    CMP AX, 9999
    JA  RR_BAD_CURR
    MOV V_CURR, AX

    CMP AX, PREV_READING[DI]    ; the meter cannot roll backward
    JB  RR_BACKWARD             ; unsigned: current < previous
    SUB AX, PREV_READING[DI]    ; consumption = current - previous
    MOV V_USAGE, AX

    CALL COMPUTE_BILL           ; fills V_RATE .. V_TOTAL
    JC  RR_OVERFLOW

    ;--- an unpaid bill is replaced only if the user agrees ---
    CMP CONS_BILL[DI], 0
    JE  RR_SAVE
    CMP BILL_STATUS[SI], 1
    JE  RR_SAVE
    LEA DX, P_REPL1
    CALL PUTS
    MOV AX, CONS_BILL[DI]
    CALL PRINT_NUM
    LEA DX, P_REPL2
    CALL PUTS
    CALL READ_NUM
    JC  RR_KEEP
    CMP AX, 1
    JE  RR_SAVE
RR_KEEP:
    LEA DX, E_KEEP
    JMP RR_FAIL

RR_BAD_CURR:
    LEA DX, E_CURR
    JMP RR_FAIL
RR_BACKWARD:
    LEA DX, E_BACK
    JMP RR_FAIL
RR_OVERFLOW:
    LEA DX, E_OVER
RR_FAIL:
    CALL PUTS
    RET

RR_SAVE:
    MOV AX, V_USAGE
    MOV LAST_USAGE[DI], AX
    MOV AX, V_TOTAL
    MOV CONS_BILL[DI], AX
    MOV BILL_STATUS[SI], 0      ; UNPAID
    CALL PRINT_BILL             ; still needs the old PREV_READING
    MOV AX, V_CURR
    MOV PREV_READING[DI], AX    ; ready for the next billing cycle

    LEA DX, OK_BILL
    CALL PUTS
    MOV AX, V_CURR
    CALL PRINT_NUM
    MOV DL, '.'
    CALL PUTC
    CALL PRINT_NL
    RET
RECORD_READING ENDP

;==============================================================================
; COMPUTE_BILL
; IN : V_USAGE = consumption, SI = record index
; OUT: V_RATE, V_BASIC, V_SYS, V_DISC, V_TOTAL. CF = 1 on 16-bit overflow
;==============================================================================
COMPUTE_BILL PROC
    MOV V_DISC, 0
    MOV V_SYS, 0

    ;--- choose the rate ---
    MOV BX, 20                  ; Commercial: flat 20
    CMP CONN_TYPE[SI], 2
    JE  CB_RATE_OK
    MOV BX, 12                  ; Residential, usage <= 100
    CMP V_USAGE, 100
    JBE CB_RATE_OK
    MOV BX, 15                  ; Residential, usage > 100
CB_RATE_OK:
    MOV V_RATE, BX

    ;--- basic charge = usage * rate ---
    MOV AX, V_USAGE
    MUL BX                      ; DX:AX = AX * BX
    CMP DX, 0                   ; DX != 0 means the product is above 65535
    JNE CB_OVERFLOW
    MOV V_BASIC, AX

    ;--- system charge applies only if usage > 0 ---
    CMP V_USAGE, 0
    JE  CB_TOTAL
    MOV V_SYS, SYS_CHARGE

    ;--- lifeline: Residential and usage <= 30 ---
    CMP CONN_TYPE[SI], 1
    JNE CB_TOTAL
    CMP V_USAGE, 30
    JA  CB_TOTAL
    MOV AX, V_BASIC
    SHR AX, 1                   ; two 1-bit shifts = SHR AX, 2
    SHR AX, 1                   ; AX / 4 = 25%
    MOV V_DISC, AX

CB_TOTAL:
    MOV AX, V_BASIC
    ADD AX, V_SYS
    JC  CB_OVERFLOW             ; the sum can also pass 65535
    SUB AX, V_DISC
    MOV V_TOTAL, AX
    CLC
    RET
CB_OVERFLOW:
    STC
    RET
COMPUTE_BILL ENDP

;==============================================================================
; PRINT_BILL - billing statement of record SI / DI, using the V_ variables
;==============================================================================
PRINT_BILL PROC
    CALL PRINT_NL
    LEA DX, LINE_DS
    CALL PUTS
    LEA DX, T_BILL
    CALL PUTS
    LEA DX, LINE_DS
    CALL PUTS
    CALL PRINT_ID_NAME_TYPE

    LEA DX, L_READ              ; previous -> current (usage units)
    CALL PUTS
    MOV AX, PREV_READING[DI]
    CALL PRINT_NUM
    LEA DX, S_ARROW
    CALL PUTS
    MOV AX, V_CURR
    CALL PRINT_NUM
    LEA DX, S_OPEN
    CALL PUTS
    MOV AX, V_USAGE
    CALL PRINT_NUM
    LEA DX, S_UNITS
    CALL PUTS
    LEA DX, S_CLOSE
    CALL PUTS
    CALL PRINT_NL

    LEA DX, L_BASIC             ; basic charge (usage x rate)
    CALL PUTS
    MOV AX, V_BASIC
    CALL PRINT_NUM
    MOV DL, 25
    CALL SET_COLUMN
    LEA DX, S_OPEN
    CALL PUTS
    MOV AX, V_USAGE
    CALL PRINT_NUM
    LEA DX, S_TIMES
    CALL PUTS
    MOV AX, V_RATE
    CALL PRINT_NUM
    LEA DX, S_CLOSE
    CALL PUTS
    CALL PRINT_NL

    LEA DX, L_SYS
    CALL PUTS
    MOV AX, V_SYS
    CALL PRINT_NUM
    CALL PRINT_NL

    LEA DX, L_DISC
    CALL PUTS
    MOV AX, V_DISC
    CALL PRINT_NUM
    CMP V_DISC, 0
    JE  PB_NO_DISC
    MOV DL, 26
    CALL SET_COLUMN
    LEA DX, S_LIFE
    CALL PUTS
PB_NO_DISC:
    CALL PRINT_NL

    LEA DX, LINE_DS
    CALL PUTS
    LEA DX, L_TOTAL
    CALL PUTS
    MOV AX, V_TOTAL
    CALL PRINT_NUM
    MOV DL, 26
    CALL SET_COLUMN
    LEA DX, S_BUNPAID
    CMP V_TOTAL, 0
    JNE PB_TAG
    LEA DX, S_BNOBILL           ; zero consumption: nothing to pay
PB_TAG:
    CALL PUTS
    CALL PRINT_NL
    LEA DX, LINE_EQ
    CALL PUTS
    RET
PRINT_BILL ENDP

;==============================================================================
; [3] RECORD_PAYMENT - cashier settlement
;==============================================================================
RECORD_PAYMENT PROC
    CALL PRINT_NL
    CALL ASK_AND_FIND
    JNC RP_FOUND
    RET

RP_FOUND:
    CMP CONS_BILL[DI], 0        ; nothing billed yet
    JE  RP_NO_BILL
    CMP BILL_STATUS[SI], 1      ; already settled
    JE  RP_ALREADY

    LEA DX, S_CONS
    CALL PUTS
    CALL PRINT_NAME
    LEA DX, S_DUE
    CALL PUTS
    MOV AX, CONS_BILL[DI]
    CALL PRINT_NUM
    CALL PRINT_NL

    LEA DX, P_CASH
    CALL PUTS
    CALL READ_NUM               ; AX = cash tendered
    JC  RP_BAD_CASH
    CMP AX, CONS_BILL[DI]
    JB  RP_SHORT

    MOV BX, TOTAL_COLLECTED
    ADD BX, CONS_BILL[DI]
    JC  RP_TOTAL_OVER           ; the accumulator is only 16-bit
    MOV TOTAL_COLLECTED, BX
    MOV BILL_STATUS[SI], 1      ; PAID

    SUB AX, CONS_BILL[DI]       ; change = cash - bill
    LEA DX, L_CHANGE
    CALL PUTS
    CALL PRINT_NUM
    CALL PRINT_NL
    LEA DX, OK_PAY1
    CALL PUTS
    MOV AX, METER_IDS[DI]
    CALL PRINT_NUM
    LEA DX, OK_PAY2
    CALL PUTS
    RET

RP_NO_BILL:
    LEA DX, E_NOBILL
    JMP RP_FAIL
RP_ALREADY:
    LEA DX, E_PAID
    JMP RP_FAIL
RP_BAD_CASH:
    LEA DX, E_CASH
    JMP RP_FAIL
RP_SHORT:
    LEA DX, E_SHORT
    JMP RP_FAIL
RP_TOTAL_OVER:
    LEA DX, E_TOTAL
RP_FAIL:
    CALL PUTS
    RET
RECORD_PAYMENT ENDP

;==============================================================================
; [4] SEARCH_STATEMENT - consumer statement of account (fixed result printing)
;==============================================================================
SEARCH_STATEMENT PROC
    CALL PRINT_NL
    CALL ASK_AND_FIND
    JNC SS_FOUND
    RET

SS_FOUND:
    CALL PRINT_NL
    LEA DX, LINE_EQ
    CALL PUTS
    LEA DX, T_STMT
    CALL PUTS
    LEA DX, LINE_EQ
    CALL PUTS
    CALL PRINT_ID_NAME_TYPE

    LEA DX, L_LATEST
    CALL PUTS
    MOV AX, PREV_READING[DI]
    CALL PRINT_NUM
    CALL PRINT_NL

    LEA DX, L_USAGE
    CALL PUTS
    MOV AX, LAST_USAGE[DI]
    CALL PRINT_NUM
    LEA DX, S_UNITS
    CALL PUTS
    CALL PRINT_NL

    LEA DX, L_CBILL
    CALL PUTS
    MOV AX, CONS_BILL[DI]
    CALL PRINT_NUM
    CALL PRINT_NL

    LEA DX, L_STATUS
    CALL PUTS
    CALL PRINT_STATUS
    CALL PRINT_NL
    LEA DX, LINE_EQ
    CALL PUTS
    RET
SEARCH_STATEMENT ENDP

;==============================================================================
; [5] MASTER_SUMMARY - table of all consumers, then the totals
; The receivables total is 32-bit (UNPAID_HI:UNPAID_LO) because ten unpaid
; bills together can be more than 65535.
;==============================================================================
MASTER_SUMMARY PROC
    CALL CLEAR_SCREEN           ; gives all 10 rows room on the screen
    MOV V_COUNT, 0
    MOV UNPAID_LO, 0
    MOV UNPAID_HI, 0

    LEA DX, WIDE_EQ
    CALL PUTS
    LEA DX, T_MASTER
    CALL PUTS
    LEA DX, WIDE_EQ
    CALL PUTS
    LEA DX, T_HEAD
    CALL PUTS
    LEA DX, WIDE_DS
    CALL PUTS

    MOV SI, 0
    MOV DI, 0
MS_LOOP:
    CMP METER_IDS[DI], 0        ; skip empty slots
    JE  MS_NEXT
    INC V_COUNT
    CALL PRINT_ROW

    CMP BILL_STATUS[SI], 1      ; paid bills are not receivables
    JE  MS_NEXT
    MOV AX, CONS_BILL[DI]       ; 0 if there is no bill yet
    ADD UNPAID_LO, AX
    ADC UNPAID_HI, 0            ; carry goes to the high word
MS_NEXT:
    INC SI                      ; next BYTE element
    ADD DI, 2                   ; next WORD element
    CMP SI, MAX_CONS
    JB  MS_LOOP

    CMP V_COUNT, 0
    JNE MS_TOTALS
    LEA DX, E_EMPTY
    CALL PUTS
MS_TOTALS:
    LEA DX, WIDE_DS
    CALL PUTS
    LEA DX, L_ACTIVE
    CALL PUTS
    MOV AX, V_COUNT
    CALL PRINT_NUM
    CALL PRINT_NL
    LEA DX, L_UNPAID
    CALL PUTS
    MOV AX, UNPAID_LO
    MOV DX, UNPAID_HI
    CALL PRINT_NUM32
    CALL PRINT_NL
    LEA DX, L_CASH
    CALL PUTS
    MOV AX, TOTAL_COLLECTED
    CALL PRINT_NUM
    CALL PRINT_NL
    LEA DX, WIDE_EQ
    CALL PUTS
    RET
MASTER_SUMMARY ENDP

;==============================================================================
; PRINT_ROW - one table row for record SI / DI
;==============================================================================
PRINT_ROW PROC
    MOV DL, 1
    CALL SET_COLUMN
    MOV AX, METER_IDS[DI]
    CALL PRINT_NUM

    MOV DL, 8
    CALL SET_COLUMN
    CALL PRINT_NAME

    MOV DL, 29
    CALL SET_COLUMN
    LEA DX, S_RES3
    CMP CONN_TYPE[SI], 1
    JE  ROW_TYPE
    LEA DX, S_COM3
ROW_TYPE:
    CALL PUTS

    MOV DL, 37
    CALL SET_COLUMN
    MOV AX, LAST_USAGE[DI]
    CALL PRINT_NUM

    MOV DL, 45
    CALL SET_COLUMN
    MOV AX, CONS_BILL[DI]
    CALL PRINT_NUM

    MOV DL, 54
    CALL SET_COLUMN
    CALL PRINT_STATUS
    CALL PRINT_NL
    RET
PRINT_ROW ENDP

;==============================================================================
; FIND_METER - linear search of METER_IDS
; IN : AX = ID to find (0 = look for an empty slot)
; OUT: CF = 0 found, SI = index, DI = index * 2.  CF = 1 not found
;==============================================================================
FIND_METER PROC
    MOV SI, 0
    MOV DI, 0
FM_LOOP:
    CMP AX, METER_IDS[DI]
    JE  FM_FOUND
    INC SI
    ADD DI, 2
    CMP SI, MAX_CONS
    JB  FM_LOOP
    STC
    RET
FM_FOUND:
    CLC
    RET
FIND_METER ENDP

;==============================================================================
; ASK_AND_FIND - prompts for an ID and searches for it
; OUT: CF = 0 found (SI / DI set).  CF = 1 not found (message already shown)
;==============================================================================
ASK_AND_FIND PROC
    CALL READ_METER_ID
    JC  AF_BAD_ID
    CALL FIND_METER
    JC  AF_NOT_FOUND
    RET                         ; CF is already 0
AF_BAD_ID:
    LEA DX, E_ID
    JMP AF_FAIL
AF_NOT_FOUND:
    LEA DX, E_NOTF
AF_FAIL:
    CALL PUTS
    STC
    RET
ASK_AND_FIND ENDP

;==============================================================================
; READ_METER_ID - OUT: AX = ID from 1001 to 9999, CF = 1 if invalid
;==============================================================================
READ_METER_ID PROC
    LEA DX, P_ID
    CALL PUTS
    CALL READ_NUM
    JC  RM_BAD
    CMP AX, 1001
    JB  RM_BAD
    CMP AX, 9999
    JA  RM_BAD
    CLC
    RET
RM_BAD:
    STC
    RET
READ_METER_ID ENDP

;==============================================================================
; READ_NUM - reads a line and converts it to an unsigned 16-bit number
; OUT: AX = value. CF = 1 if blank, not numeric, or above 65535
; Formula per digit: value = value * 10 + digit
;==============================================================================
READ_NUM PROC
    PUSH BX
    PUSH CX
    PUSH DX
    PUSH SI

    LEA DX, NUM_MAX
    MOV AH, 0AH                 ; DOS buffered input
    INT 21H
    CALL PRINT_NL

    MOV CL, NUM_LEN
    MOV CH, 0                   ; CX = number of characters typed
    MOV AX, 0                   ; AX = running value
    CMP CX, 0
    JE  RN_BAD
    LEA SI, NUM_TXT
RN_LOOP:
    MOV BX, 10
    MUL BX                      ; DX:AX = value * 10
    CMP DX, 0
    JNE RN_BAD
    MOV BL, [SI]
    CMP BL, '0'
    JB  RN_BAD
    CMP BL, '9'
    JA  RN_BAD
    SUB BL, '0'                 ; ASCII to digit
    MOV BH, 0
    ADD AX, BX
    JC  RN_BAD                  ; passed 65535
    INC SI
    LOOP RN_LOOP
    CLC
    JMP RN_DONE
RN_BAD:
    STC
RN_DONE:
    POP SI                      ; POP does not change CF
    POP DX
    POP CX
    POP BX
    RET
READ_NUM ENDP

;==============================================================================
; READ_NAME - reads up to 19 characters into NAM_TXT
; OUT: CF = 1 if blank, starts with a space, or contains '$'
;==============================================================================
READ_NAME PROC
    LEA DX, NAM_MAX
    MOV AH, 0AH
    INT 21H
    CALL PRINT_NL
    MOV CL, NAM_LEN
    MOV CH, 0
    CMP CX, 0
    JE  NM_BAD
    LEA BX, NAM_TXT
    MOV AL, [BX]
    CMP AL, ' '
    JE  NM_BAD
NM_LOOP:
    MOV AL, [BX]
    CMP AL, '$'                 ; '$' ends a DOS string, so it is not allowed
    JE  NM_BAD
    INC BX
    LOOP NM_LOOP
    CLC
    RET
NM_BAD:
    STC
    RET
READ_NAME ENDP

;==============================================================================
; NAME_OFFSET - OUT: BX = SI * 20, the start of the name inside CONS_NAMES
;==============================================================================
NAME_OFFSET PROC
    PUSH AX
    PUSH DX
    MOV AX, SI
    MOV BX, NAME_SIZE
    MUL BX
    MOV BX, AX
    POP DX
    POP AX
    RET
NAME_OFFSET ENDP

;==============================================================================
; STORE_NAME - clears slot SI to '$', copies NAM_TXT, and adds '$' terminator
;==============================================================================
STORE_NAME PROC
    PUSH AX
    PUSH CX
    PUSH DI

    CALL NAME_OFFSET
    PUSH BX
    MOV CX, NAME_SIZE
SN_CLEAR:
    MOV CONS_NAMES[BX], '$'
    INC BX
    LOOP SN_CLEAR
    POP BX

    MOV CL, NAM_LEN
    MOV CH, 0
    CMP CX, NAME_SIZE - 1
    JBE SN_LEN_OK
    MOV CX, NAME_SIZE - 1
SN_LEN_OK:
    JCXZ SN_DONE
    LEA DI, NAM_TXT
SN_LOOP:
    MOV AL, [DI]
    MOV CONS_NAMES[BX], AL
    INC DI
    INC BX
    LOOP SN_LOOP
    MOV CONS_NAMES[BX], '$'     ; at most byte 20 of the slot

SN_DONE:
    POP DI
    POP CX
    POP AX
    RET
STORE_NAME ENDP

;==============================================================================
; PRINT_NAME / PRINT_TYPE / PRINT_STATUS - fields of record SI / DI
;==============================================================================
PRINT_NAME PROC
    CALL NAME_OFFSET
    LEA DX, CONS_NAMES[BX]
    CALL PUTS
    RET
PRINT_NAME ENDP

PRINT_TYPE PROC
    LEA DX, S_RES
    CMP CONN_TYPE[SI], 1
    JE  PT_SHOW
    LEA DX, S_COM
PT_SHOW:
    CALL PUTS
    RET
PRINT_TYPE ENDP

PRINT_STATUS PROC
    LEA DX, S_NOBILL
    CMP CONS_BILL[DI], 0
    JE  PS_SHOW
    LEA DX, S_UNPAID
    CMP BILL_STATUS[SI], 1
    JNE PS_SHOW
    LEA DX, S_PAID
PS_SHOW:
    CALL PUTS
    RET
PRINT_STATUS ENDP

;==============================================================================
; PRINT_ID_NAME_TYPE - the three lines shared by both statements
;==============================================================================
PRINT_ID_NAME_TYPE PROC
    LEA DX, L_ID
    CALL PUTS
    MOV AX, METER_IDS[DI]
    CALL PRINT_NUM
    CALL PRINT_NL
    LEA DX, L_NAME
    CALL PUTS
    CALL PRINT_NAME
    CALL PRINT_NL
    LEA DX, L_TYPE
    CALL PUTS
    CALL PRINT_TYPE
    CALL PRINT_NL
    RET
PRINT_ID_NAME_TYPE ENDP

;==============================================================================
; PRINT_NUM   - prints AX as unsigned decimal
; PRINT_NUM32 - prints DX:AX as unsigned decimal
; Divides by 10 repeatedly, pushes each remainder, then prints them in reverse.
; The 32-bit division is done in two steps: high word first, then low word.
;==============================================================================
PRINT_NUM PROC
    PUSH DX
    MOV DX, 0
    CALL PRINT_NUM32
    POP DX
    RET
PRINT_NUM ENDP

PRINT_NUM32 PROC
    PUSH AX
    PUSH BX
    PUSH CX
    PUSH DX
    PUSH SI
    PUSH DI
    MOV SI, AX                  ; SI = low word
    MOV DI, DX                  ; DI = high word
    MOV BX, 10
    MOV CX, 0                   ; CX = digit count
PN_DIVIDE:
    MOV AX, DI
    MOV DX, 0
    DIV BX                      ; high word / 10
    MOV DI, AX
    MOV AX, SI
    DIV BX                      ; (remainder : low word) / 10
    MOV SI, AX
    PUSH DX                     ; DX = digit 0..9
    INC CX
    MOV AX, SI
    OR  AX, DI                  ; stop when the whole quotient is 0
    JNZ PN_DIVIDE
PN_PRINT:
    POP DX
    ADD DL, '0'                 ; digit to ASCII
    CALL PUTC
    LOOP PN_PRINT
    POP DI
    POP SI
    POP DX
    POP CX
    POP BX
    POP AX
    RET
PRINT_NUM32 ENDP

;==============================================================================
; SCREEN HELPERS - all of them preserve AX
;==============================================================================
PUTS PROC                       ; DX = address of a '$'-terminated string
    PUSH AX
    MOV AH, 09H
    INT 21H
    POP AX
    RET
PUTS ENDP

PUTC PROC                       ; DL = character
    PUSH AX
    MOV AH, 02H
    INT 21H
    POP AX
    RET
PUTC ENDP

PRINT_NL PROC
    PUSH DX
    LEA DX, NEWLINE
    CALL PUTS
    POP DX
    RET
PRINT_NL ENDP

SET_COLUMN PROC                 ; DL = column, the row stays the same
    PUSH AX
    PUSH BX
    PUSH CX
    PUSH DX
    MOV BH, 0                   ; video page 0
    MOV AH, 03H                 ; BIOS: get cursor, DH = row
    INT 10H
    POP CX                      ; CL = requested column
    PUSH CX
    MOV DL, CL
    MOV AH, 02H                 ; BIOS: set cursor to DH, DL
    INT 10H
    POP DX
    POP CX
    POP BX
    POP AX
    RET
SET_COLUMN ENDP

CLEAR_SCREEN PROC
    PUSH AX
    PUSH BX
    PUSH CX
    PUSH DX

    MOV AH, 06H                 ; BIOS: scroll up window
    MOV AL, 00H                 ; clear entire window
    MOV BH, 07H                 ; normal attribute
    MOV CX, 0000H               ; top-left (row 0, col 0)
    MOV DX, 184FH               ; bottom-right (row 24, col 79)
    INT 10H

    MOV BH, 00H                 ; page 0
    MOV DX, 0000H               ; cursor to row 0, col 0
    MOV AH, 02H
    INT 10H

    POP DX
    POP CX
    POP BX
    POP AX
    RET
CLEAR_SCREEN ENDP

END MAIN
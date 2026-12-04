.section .text
.global _start

_start:
	# GPIO pins are inputs after reset: GPIO_DIR = 0 (outputs) for the result
	addi x31, x0, 1
	slli x31, x31, 32
	sd   x0, 8(x31)
	addi x31, x0, 0

    li x1, 5
    li x2, 7
    add x3, x1, x2

    li x4, 12
    bne x3, x4, fail

pass:
    li x5, 0x1000
    li x6, 1
    sd x6, 0(x5)

loop:
    j loop

fail:
    li x5, 0x1008
    li x6, 0
    sd x6, 0(x5)

    j fail

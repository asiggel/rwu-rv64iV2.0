# RISC-V Assembly              Description
# CGU0 on the data bus (address decoder, read mux, Wishbone slave BPI):
#   1. CGU_ID (0x1_0000_0400) reads 0x10
#   2. an unused offset (0x08) reads 0
#   3. CGU_ID is read-only: a write does not change it
# Prints 0x43 if all checks pass, else 0xEE.
.global _start

_start:
	# GPIO pins are inputs after reset: GPIO_DIR = 0 (outputs) for the result
	addi x31, x0, 1
	slli x31, x31, 32
	sd   x0, 8(x31)
	addi x31, x0, 0
	addi x2, x0, 0x100     # GPIO base address
	slli x2, x2, 24        # x2 = 0x00000001_00000000
	addi x3, x2, 0x400     # x3 = CGU0 base 0x00000001_00000400
	addi x10, x0, 0xEE     # result if a check fails
	# 1. ID
	ld   x4, 0(x3)
	addi x5, x0, 0x10
	bne  x4, x5, fail
	# 2. unused offset
	ld   x4, 8(x3)
	bne  x4, x0, fail
	# 3. ID is read-only
	addi x6, x0, -1
	sd   x6, 0(x3)
	ld   x4, 0(x3)
	bne  x4, x5, fail
	addi x10, x0, 0x43
fail:
	sb   x10, 16(x2)       # print result
	jal  x0, done
done:   beq  x2, x2, done

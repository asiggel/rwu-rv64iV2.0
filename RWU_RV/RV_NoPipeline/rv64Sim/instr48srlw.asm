# Row 48 (Table B.2): srlw - shift right logical word
.global _start
_start:
	# GPIO pins are inputs after reset: GPIO_DIR = 0 (outputs) for the result
	addi x31, x0, 1
	slli x31, x31, 32
	sd   x0, 8(x31)
	addi x31, x0, 0
	addi x2, x0, 0x100
	slli x2, x2, 24
	# 96 srlw 1 = 48
	addi x4, x0, 96
	addi x5, x0, 1
	srlw x6, x4, x5        # x6 = 48
	# RV64I sign-extends the 32-bit result: srlw by 0 of 0x80000000
	# must give 0xFFFFFFFF80000000 (a zero-extending ALU gives 49 below)
	lui  x7, 0x80000
	srlw x8, x7, x0
	srai x9, x8, 63        # -1 if bit 63 set
	addi x9, x9, 1         # 0 if correct, 1 if zero-extended
	# 0x80000000 srlw 1 = 0x40000000, upper word 0
	srlw x11, x7, x5
	srai x12, x11, 63      # 0 if correct
	sub  x9, x9, x12
	addi x10, x6, 0
	add  x10, x10, x9
	sb   x10, 16(x2)       # print 48 -> test ok
	jal  x0, done
done:   beq  x2, x2, done

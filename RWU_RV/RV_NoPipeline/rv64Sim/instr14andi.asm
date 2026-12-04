# Row 14 (Table B.1): andi - AND immediate
.global _start
_start:
	# GPIO pins are inputs after reset: GPIO_DIR = 0 (outputs) for the result
	addi x31, x0, 1
	slli x31, x31, 32
	sd   x0, 8(x31)
	addi x31, x0, 0
	addi x2, x0, 0x100
	slli x2, x2, 24
	# 0xFF & 14 = 14
	addi x4, x0, -1       # x4 = 0xFF...FF
	andi x5, x4, 14       # x5 = 14
	addi x10, x5, 0
	sb   x10, 16(x2)      # print 14 -> test ok
	jal  x0, done
done:   beq  x2, x2, done

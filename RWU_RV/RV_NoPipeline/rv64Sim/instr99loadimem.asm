# RISC-V Assembly              Description
.global _start


	# GPIO is at address 64'h00000001_00000000 - 64'h00000001_0000005F
	# Our debug output is at 0x0000_0001_0000_0010
_start:
	# GPIO pins are inputs after reset: GPIO_DIR = 0 (outputs) for the result
	addi x31, x0, 1
	slli x31, x31, 32
	sd   x0, 8(x31)
	addi x31, x0, 0
	lui  x2, 0x10000       # set GPIO address
	slli x2, x2, 4         # generate GPIO base address
	# set data
	addi x10, x0, 0x1E     # data should be 1D - this is the check 
	# print
	sb   x10, 16(x2)
	### done
        jal  x0, done          # jump to end
done:   beq  x2, x2, done      # 50 infinite loop

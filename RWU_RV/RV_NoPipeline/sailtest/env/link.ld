/* link.ld -- riscv-arch-test on RV_NoPipeline, simulation config ARCHTEST_MEM
   (as_pack.sv): code in the I-Mem from 0x0 (2 MiB), data, signature and
   tohost in the D-Mem window from 0x200000. Harvard on the DUT, one flat
   memory with the same addresses in the reference model. */
OUTPUT_ARCH("riscv")
ENTRY(rvtest_entry_point)

MEMORY
{
  IMEM (rx) : ORIGIN = 0x00000000, LENGTH = 2M
  DMEM (rw) : ORIGIN = 0x00200000, LENGTH = 2M
}

SECTIONS
{
  /* the Vitis toolchain puts a build-id note at 0x0, before the entry point;
     the CPU starts at 0x0 */
  /DISCARD/  : { *(.note.gnu.build-id) }
  .text.init : { ASSERT(. == 0, "entry point must be at the reset vector 0x0"); *(.text.init) } > IMEM
  .text      : { *(.text) *(.text.*) } > IMEM
  .tohost    : ALIGN(8) { *(.tohost) } > DMEM
  .data      : ALIGN(8) { *(.data) *(.data.*) *(.sdata) *(.sdata.*) } > DMEM
  .bss       : ALIGN(8) { *(.bss) *(.sbss) } > DMEM
  _end = .;
}

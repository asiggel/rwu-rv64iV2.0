/* link.ld -- riscv-dv programs on RV_NoPipeline (Harvard)
   Code (I-Mem) from 0x0, all data sections of riscv-dv (tohost, data pages,
   user and kernel stack) in one output section .data in the D-Mem window
   from 0x200000, so run_sailtest.write_images can build both images. */
OUTPUT_ARCH("riscv")
ENTRY(_start)

MEMORY
{
  IMEM (rx)  : ORIGIN = 0x00000000, LENGTH = 2M
  DMEM (rw)  : ORIGIN = 0x00200000, LENGTH = 2M
}

SECTIONS
{
  /DISCARD/ : { *(.note.gnu.build-id) }
  .text : { *(.text.init) *(.text) *(.text.*) } > IMEM
  .data : {
    *(.tohost) *(.data) *(.data.*) *(.sdata) *(.sdata.*)
    *(.user_stack) *(.kernel_stack) *(.sbss) *(.bss) *(COMMON)
  } > DMEM
  _end = .;
}

# OV7670 camera to VGA on the DE1-SoC

A Verilog design for the DE1-SoC (Cyclone V) that configures an OV7670 camera module over SCCB, captures its video into an on-chip frame buffer and displays it on a VGA monitor with real-time image filters.

## Controls

![Keys, switches and LEDs](images/controls.png)


## How it works

- The camera is configured to output QVGA (320x240) in RGB565.
- Each frame is stored in on-chip RAM (76800 x 16 bit).
- The VGA controller outputs 640x480 @ 60 Hz, showing every stored pixel as a 2x2 block.
- The PLL generates a 24 MHz camera clock (XCLK) and a 25.175 MHz VGA pixel clock from the 50 MHz board clock.

Design hierarchy: `de1soc_ov7670_top` instantiates `sys_pll`, `ov7670_config` (with `ov7670_registers` and `sccb_master`), `ov7670_capture`, `frame_buffer`, `vga_controller` and `seven_seg_display`.

![Simplified block diagram](images/block.png)

## Hardware and physical pin assigment

- DE1-SoC board, Quartus Prime
- OV7670 camera module (no FIFO), connected to **GPIO 1**
- VGA monitor

| OV7670 | GPIO 1 header pin | OV7670 | GPIO 1 header pin |
|--------|-------------------|--------|-------------------|
| 3.3V   | 29                | D4     | 10                |
| GND    | 30                | D3     | 13                |
| SCL    | 1                 | D2     | 14                |
| SDA    | 2                 | D1     | 15                |
| VS     | 3                 | D0     | 16                |
| HS     | 4                 | RESET  | 17                |
| PCLK   | 5                 | PWDN   | 18                |
| XCLK   | 6                 | D7     | 7                 |
| D6     | 8                 | D5     | 9                 |

![Live camera output on the VGA monitor](images/demo.png)



## Possible future extensions

- Full timing analysis and proper constraints across process, voltage and temperature.
- External SDRAM, to buffer full 640x480 frames instead of QVGA.
- More image filters.
- Night vision: the sensor may be sensitive to infrared, so adding IR LEDs could allow imaging in the dark.
- Use the design as a front end that streams frames to the HPS (dual-core ARM Cortex-A9), possibly running OpenCV on embedded Linux for object or scene recognition.


## Notes

- Colour output requires the undocumented register `0xB0 = 0x84`.


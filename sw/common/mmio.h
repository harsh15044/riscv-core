#ifndef MMIO_H
#define MMIO_H

#include <stdint.h>

/* This linker symbol keeps software addresses in step with the selected map. */
extern volatile uint32_t __mmio_base[];

static inline volatile uint32_t *mmio_reg(unsigned int offset)
{
    return &__mmio_base[offset / 4u];
}

#define UART_TX     (*mmio_reg(0x00))
#define UART_STATUS (*mmio_reg(0x04))
#define LEDS        (*mmio_reg(0x08))
#define SWITCHES    (*mmio_reg(0x0c))

#endif

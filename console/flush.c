#include <stdio.h>

// Keep synchronous progress in order with the asynchronous descriptor writer.
void moonsh_console_flush_stdout(void) {
    fflush(stdout);
}

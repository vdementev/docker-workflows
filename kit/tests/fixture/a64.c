/* aarch64 fixtures without a C library: nothing exported from the executables. */
#ifdef DATA
int kit_fixture_data = 1;
#else
static __attribute__((noinline)) int twice(volatile int *p) { return *p * 2; }

__attribute__((visibility("hidden"), noreturn)) void _start(void)
{
    volatile int x = 1;
    volatile int sum = twice(&x) + 1;
    for (;;)
        x = sum;
}
#endif

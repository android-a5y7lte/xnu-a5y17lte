/*
 * physpeek ADDR[:COUNT] ...   read-only: print COUNT (default 1) 32-bit words at physical ADDR through an mmap of
 * /dev/mem, one per line. A word that bus-errors prints "BUSERR" and the run goes on. Never writes. Built static
 * for aarch64 (aarch64-linux-gnu-gcc -static) so it runs on Android (LineageOS dump, EVIDENCE 151) as well as Nura.
 */
#include <fcntl.h>
#include <setjmp.h>
#include <signal.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <sys/mman.h>
#include <unistd.h>

static sigjmp_buf jb;
static void onbus(int s) { (void)s; siglongjmp(jb, 1); }

int main(int argc, char **argv)
{
	int fd = open("/dev/mem", O_RDONLY | O_SYNC), i;
	long pg = sysconf(_SC_PAGESIZE);

	if (fd < 0) { perror("/dev/mem"); return 1; }
	signal(SIGBUS, onbus);
	for (i = 1; i < argc; i++) {
		unsigned long a = strtoul(argv[i], NULL, 0), n = 1;
		char *c = argv[i];
		while (*c && *c != ':') c++;
		if (*c == ':') n = strtoul(c + 1, NULL, 0);
		for (unsigned long k = 0; k < n; k++, a += 4) {
			unsigned long base = a & ~(pg - 1);
			volatile uint32_t *m;
			uint32_t v;

			m = mmap(NULL, pg, PROT_READ, MAP_SHARED, fd, base);
			if (m == MAP_FAILED) { printf("%#010lx: MAPFAIL\n", a); continue; }
			if (sigsetjmp(jb, 1)) { printf("%#010lx: BUSERR\n", a); munmap((void *)m, pg); continue; }
			v = m[(a - base) / 4];
			printf("%#010lx: %#010x\n", a, v);
			munmap((void *)m, pg);
		}
	}
	return 0;
}

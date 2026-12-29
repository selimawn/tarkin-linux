/* Bounded, alarm-guarded copy. Usage: tarkin-readfile SRC DST MAXBYTES TIMEOUT_SEC
   Writes at most MAXBYTES. Exits 0 on success, 1 on I/O error, 124 on timeout, 2 on usage. */
#include <fcntl.h>
#include <signal.h>
#include <stdio.h>
#include <stdlib.h>
#include <unistd.h>
#include <errno.h>

static void on_alrm(int s)
{
	(void)s;
	_exit(124);
}

int main(int argc, char **argv)
{
	int in, out, n, max, to, tot = 0;
	char buf[4096];

	if (argc != 5) {
		fprintf(stderr, "usage: tarkin-readfile SRC DST MAXBYTES TIMEOUT_SEC\n");
		return 2;
	}
	max = atoi(argv[3]);
	to = atoi(argv[4]);
	if (max <= 0)
		max = 1048576;
	if (to <= 0)
		to = 2;
	signal(SIGALRM, on_alrm);
	alarm(to);
	in = open(argv[1], O_RDONLY);
	if (in < 0)
		return 1;
	out = open(argv[2], O_WRONLY | O_CREAT | O_TRUNC, 0644);
	if (out < 0)
		return 1;
	while (tot < max) {
		int chunk = (max - tot > (int)sizeof buf) ? (int)sizeof buf : (max - tot);
		n = read(in, buf, chunk);
		if (n < 0) {
			if (errno == EINTR)
				continue;
			return 1;
		}
		if (n == 0)
			break;
		if (write(out, buf, n) != n)
			return 1;
		tot += n;
	}
	alarm(0);
	close(in);
	close(out);
	return 0;
}

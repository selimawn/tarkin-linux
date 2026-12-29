/* evread: list evdev devices, dump capabilities, optionally record events.
   Read-only: no EVIOCGRAB. Never prints EVIOCGUNIQ (often a serial). */
#include <stdio.h>
#include <fcntl.h>
#include <unistd.h>
#include <poll.h>
#include <string.h>
#include <stdlib.h>
#include <time.h>
#include <sys/ioctl.h>
#include <linux/input.h>

static int evbit_test(const unsigned int *b, int t)
{
	return b[t / (8 * (int)sizeof(unsigned int))] &
	       (1U << (t % (8 * (int)sizeof(unsigned int))));
}

static void bits(const char *label, int fd, int type, int max)
{
	unsigned long b[(KEY_MAX / 8 / sizeof(unsigned long)) + 2];
	int n = 0;
	memset(b, 0, sizeof b);
	if (ioctl(fd, EVIOCGBIT(type, sizeof b), b) < 0)
		return;
	printf("  %s:", label);
	for (int i = 0; i <= max; i++) {
		if (b[i / (8 * (int)sizeof(unsigned long))] &
		    (1UL << (i % (8 * (int)sizeof(unsigned long))))) {
			printf(" %d", i);
			n++;
			if (n >= 256) {
				printf(" ...");
				break;
			}
		}
	}
	if (!n)
		printf(" (none)");
	printf("\n");
}

static void caps(int evnum, int fd, const char *name)
{
	unsigned int evbit[(EV_MAX / 8 / sizeof(unsigned int)) + 2];
	struct input_id id;
	printf("==== event%d name=\"%s\" ====\n", evnum, name);
	memset(&id, 0, sizeof id);
	if (ioctl(fd, EVIOCGID, &id) == 0)
		printf("  id: bustype=%u vendor=0x%04x product=0x%04x version=0x%04x\n",
		       id.bustype, id.vendor, id.product, id.version);
	memset(evbit, 0, sizeof evbit);
	if (ioctl(fd, EVIOCGBIT(0, sizeof evbit), evbit) < 0)
		return;
	printf("  ev-types:");
	for (int t = 0; t <= EV_MAX; t++)
		if (evbit_test(evbit, t))
			printf(" %d", t);
	printf("\n");
	{
		unsigned long prop[(INPUT_PROP_MAX / 8 / sizeof(unsigned long)) + 2];
		int n = 0;
		memset(prop, 0, sizeof prop);
		if (ioctl(fd, EVIOCGPROP(sizeof prop), prop) == 0) {
			printf("  PROP:");
			for (int i = 0; i <= INPUT_PROP_MAX; i++) {
				if (prop[i / (8 * (int)sizeof(unsigned long))] &
				    (1UL << (i % (8 * (int)sizeof(unsigned long))))) {
					printf(" %d", i);
					n++;
				}
			}
			if (!n)
				printf(" (none)");
			printf("\n");
		}
	}
	if (evbit_test(evbit, EV_KEY))
		bits("KEY", fd, EV_KEY, KEY_MAX);
	if (evbit_test(evbit, EV_REL))
		bits("REL", fd, EV_REL, REL_MAX);
	if (evbit_test(evbit, EV_ABS)) {
		unsigned long abbit[(ABS_MAX / 8 / sizeof(unsigned long)) + 2];
		bits("ABS", fd, EV_ABS, ABS_MAX);
		memset(abbit, 0, sizeof abbit);
		if (ioctl(fd, EVIOCGBIT(EV_ABS, sizeof abbit), abbit) == 0) {
			for (int a = 0; a <= ABS_MAX; a++) {
				struct input_absinfo abs;
				if (!(abbit[a / (8 * (int)sizeof(unsigned long))] &
				      (1UL << (a % (8 * (int)sizeof(unsigned long))))))
					continue;
				memset(&abs, 0, sizeof abs);
				if (ioctl(fd, EVIOCGABS(a), &abs) == 0)
					printf("    abs %d: min=%d max=%d fuzz=%d flat=%d res=%d value=%d\n",
					       a, abs.minimum, abs.maximum, abs.fuzz,
					       abs.flat, abs.resolution, abs.value);
			}
		}
	}
	if (evbit_test(evbit, EV_MSC))
		bits("MSC", fd, EV_MSC, MSC_MAX);
	if (evbit_test(evbit, EV_SW))
		bits("SW", fd, EV_SW, SW_MAX);
	if (evbit_test(evbit, EV_LED))
		bits("LED", fd, EV_LED, LED_MAX);
	fflush(stdout);
}

static void usage(void)
{
	fprintf(stderr,
		"usage: evread [-c] [-t SECONDS]\n"
		"  -c  print capabilities of each /dev/input/event*\n"
		"      (alone, -c does not wait; equivalent to -t 0)\n"
		"  -t  record KEY/ABS/REL/MSC events for SECONDS then exit\n"
		"      (default: forever, unless only -c is given)\n"
		"  read-only, no grab; EVIOCGUNIQ is never printed\n");
}

static int elapsed_ms(const struct timespec *t0)
{
	struct timespec t1;
	clock_gettime(CLOCK_MONOTONIC, &t1);
	return (int)((t1.tv_sec - t0->tv_sec) * 1000 +
		     (t1.tv_nsec - t0->tv_nsec) / 1000000);
}

int main(int argc, char **argv)
{
	struct pollfd p[32];
	char names[32][128];
	int n = 0, opt, show_caps = 0, timeout_ms = -1;
	struct timespec t0;

	while ((opt = getopt(argc, argv, "ct:h")) != -1) {
		if (opt == 'c')
			show_caps = 1;
		else if (opt == 't')
			timeout_ms = atoi(optarg) * 1000;
		else {
			usage();
			return opt == 'h' ? 0 : 2;
		}
	}
	/* -c alone used to poll forever (timeout_ms stayed -1). Caps-only. */
	if (show_caps && timeout_ms < 0)
		timeout_ms = 0;
	for (int i = 0; i < 32; i++) {
		char path[64];
		int fd;
		snprintf(path, sizeof path, "/dev/input/event%d", i);
		fd = open(path, O_RDONLY | O_NONBLOCK);
		if (fd < 0)
			continue;
		names[n][0] = 0;
		ioctl(fd, EVIOCGNAME(sizeof names[n]), names[n]);
		if (show_caps)
			caps(i, fd, names[n]);
		else
			printf("event%d: %s\n", i, names[n]);
		p[n].fd = fd;
		p[n].events = POLLIN;
		n++;
	}
	if (!n) {
		printf("no /dev/input/event* devices\n");
		return 1;
	}
	fflush(stdout);
	if (timeout_ms == 0)
		return 0;
	clock_gettime(CLOCK_MONOTONIC, &t0);
	for (;;) {
		int slice = -1, pr;
		if (timeout_ms >= 0) {
			slice = timeout_ms - elapsed_ms(&t0);
			if (slice <= 0)
				return 0;
		}
		pr = poll(p, n, slice);
		if (pr < 0)
			return 1;
		if (pr == 0)
			return 0;
		for (int j = 0; j < n; j++)
			if (p[j].revents & POLLIN) {
				struct input_event e;
				while (read(p[j].fd, &e, sizeof e) == sizeof e) {
					if (e.type == EV_KEY)
						printf("[%s] KEY code=%u value=%d\n",
						       names[j], e.code, e.value);
					else if (e.type == EV_ABS)
						printf("[%s] ABS code=%u value=%d\n",
						       names[j], e.code, e.value);
					else if (e.type == EV_REL)
						printf("[%s] REL code=%u value=%d\n",
						       names[j], e.code, e.value);
					else if (e.type == EV_MSC)
						printf("[%s] MSC code=%u value=%d\n",
						       names[j], e.code, e.value);
				}
				fflush(stdout);
			}
	}
}

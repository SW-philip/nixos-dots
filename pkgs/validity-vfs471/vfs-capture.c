/* Take one swipe from vcsFPService and write it to stdout: int32 width, int32 height,
 * then width*height grey bytes. Exits 1 on failure, 2 on a swipe it couldn't use.
 *
 * The calls are the ones in rindeal/libfprint-vfs_proprietary-driver (LGPL-2.1). */
#define _GNU_SOURCE
#include <dlfcn.h>
#include <signal.h>
#include <stdarg.h>
#include <stdint.h>
#include <stdio.h>
#include <sys/stat.h>
#include <unistd.h>

struct vfs_data { void *ctx, *image, *enroll; };
enum { FPRINT_MATCHER = 3, CAPTURE_COMPLETE = 1 };

int vfs_set_matcher_type(int);
int vfs_dev_init(struct vfs_data *);
int vfs_capture(struct vfs_data *, int);
int vfs_get_img_width(struct vfs_data *);
int vfs_get_img_height(struct vfs_data *);
int vfs_get_img_datasize(struct vfs_data *);
unsigned char *vfs_get_img_data(struct vfs_data *);
void vfs_free_img_data(unsigned char *);
void vfs_clean_handles(struct vfs_data *);
void vfs_dev_exit(struct vfs_data *);

/* The library logs every step to syslog: send it to stderr instead. */
void openlog(const char *ident, int option, int facility) { }
void syslog(int priority, const char *format, ...)
{
	va_list ap;
	va_start(ap, format);
	vfprintf(stderr, format, ap);
	va_end(ap);
	fputc('\n', stderr);
}

/* The library takes each message from the daemon with one read() and drops it if any is
 * missing. A picture is bigger than a pipe holds (64 KiB), and since Linux 5.5 a read no
 * longer waits for the writer to add the rest: keep reading until it is all here. */
ssize_t read(int fd, void *buf, size_t len)
{
	static ssize_t (*next)(int, void *, size_t);
	struct stat st;
	size_t got = 0;

	if (!next)
		next = (ssize_t (*)(int, void *, size_t))dlsym(RTLD_NEXT, "read");
	if (fstat(fd, &st) || !S_ISFIFO(st.st_mode))
		return next(fd, buf, len);
	while (got < len) {
		ssize_t n = next(fd, (char *)buf + got, len - got);
		if (n < 0 && !got)
			return n;
		if (n <= 0)
			break;
		got += n;
	}
	return got;
}

static volatile int status = 1;

static void timed_out(int sig)
{
	_exit(status);
}

static int put(int fd, const void *buf, size_t len)
{
	for (const char *p = buf; len > 0;) {
		ssize_t n = write(fd, p, len);
		if (n <= 0)
			return -1;
		p += n;
		len -= n;
	}
	return 0;
}

int main(void)
{
	/* The library prints to stdout, so keep the real one for the picture. */
	int out = dup(STDOUT_FILENO);
	struct vfs_data d = { 0 };

	dup2(STDERR_FILENO, STDOUT_FILENO);
	signal(SIGALRM, timed_out);
	alarm(8); /* vfs_dev_init can hang for good on a confused daemon */
	/* vfs_wait_for_service() only shells out to pidof: systemd orders us after the daemon. */
	if (vfs_set_matcher_type(FPRINT_MATCHER) || vfs_dev_init(&d)) {
		fprintf(stderr, "vfs-capture: no answer from vcsFPService\n");
		return 1;
	}
	alarm(0);
	fprintf(stderr, "vfs-capture: ready\n");

	int r = vfs_capture(&d, 1);
	if (r == CAPTURE_COMPLETE) {
		int32_t size[2] = { vfs_get_img_width(&d), vfs_get_img_height(&d) };
		unsigned char *img = vfs_get_img_data(&d);
		if (img && size[0] > 0 && size[1] > 0 && vfs_get_img_datasize(&d) >= size[0] * size[1])
			status = put(out, size, sizeof size) || put(out, img, (size_t)size[0] * size[1]);
		if (img)
			vfs_free_img_data(img);
	} else {
		fprintf(stderr, "vfs-capture: capture returned %d\n", r);
		status = 2;
	}
	close(out);
	alarm(3); /* the picture is out, so a stuck goodbye doesn't matter */
	vfs_clean_handles(&d);
	vfs_dev_exit(&d);
	return status;
}

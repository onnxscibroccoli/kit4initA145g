CC ?= clang
CFLAGS ?= -O2 -Wall -Wextra -Werror -std=c11
LDFLAGS ?=
PREFIX ?= /data/local/tmp/disu/bin

all: dirtyinit-sud disu_shim disu-ctl

dirtyinit-sud: dirtyinit-sud.c disu_proto.h
	$(CC) $(CFLAGS) -o $@ dirtyinit-sud.c $(LDFLAGS)

disu_shim: disu_shim.c disu_proto.h
	$(CC) $(CFLAGS) -o $@ disu_shim.c $(LDFLAGS)

disu-ctl: disu-ctl.c disu_proto.h
	$(CC) $(CFLAGS) -o $@ disu-ctl.c $(LDFLAGS)

install: all
	mkdir -p "$(PREFIX)"
	install -m 0755 dirtyinit-sud "$(PREFIX)/dirtyinit-sud"
	install -m 0755 disu_shim "$(PREFIX)/su"
	install -m 0755 disu-ctl "$(PREFIX)/disu-ctl"

clean:
	rm -f dirtyinit-sud disu_shim disu-ctl

.PHONY: all install clean

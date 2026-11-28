PREFIX ?= /usr/local
TCLSH ?= tclsh9.1
pkgdir = $(DESTDIR)$(PREFIX)/lib/ttrek-web-patch0.1.0

.PHONY: install test
install:
	install -d "$(pkgdir)/library"
	install -m 644 pkgIndex.tcl app.json README.md "$(pkgdir)/"
	install -m 644 library/patch.tcl "$(pkgdir)/library/"

test:
	TCLLIBPATH="$(CURDIR) $$TCLLIBPATH" $(TCLSH) tests/patch.test

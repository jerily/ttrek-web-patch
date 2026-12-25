PREFIX ?= /usr/local
TCLSH ?= tclsh9.1
pkgdir = $(DESTDIR)$(PREFIX)/lib/ttrek-web-patch0.2.0

.PHONY: install test
install:
	install -d "$(pkgdir)/library" "$(pkgdir)/sql"
	cp -R i18n "$(pkgdir)/"
	install -m 644 pkgIndex.tcl LICENSE app.json README.md "$(pkgdir)/"
	install -m 644 library/*.tcl "$(pkgdir)/library/"
	install -m 644 sql/queue.json "$(pkgdir)/sql/"

test:
	TCLLIBPATH="$(CURDIR) $$TCLLIBPATH" $(TCLSH) tests/patch.test

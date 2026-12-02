.DEFAULT_GOAL:=compile

SHELL:=/bin/zsh -i
PWD:=$(shell pwd)

-include config.mk

MAN_INSTALL_DIR?=/usr/local/share/man/man1

MANPAGE_1=$(MAN_INSTALL_DIR)/azimuth.1


##
## Build
BUILD_DIR:= build
$(BUILD_DIR):
	mkdir $@


##
## Scripts
%.zwc: $(wildcard %/*)
	$(info += Compiling file $@)
	$(info += Compiling functions [$(notdir $(wildcard $(basename $@)/*))])
	zsh -c 'fpath=("$(PWD)/$(basename $@)" $$fpath); \
		autoload +X $(notdir $(wildcard $(basename $@)/*)); \
		zcompile -cam $@ $(notdir $(wildcard $(basename $@)/*))'


main.zsh.zwc : main.zsh
	zsh -vc 'fpath=("$(PWD)/functions" "$(PWD)/completions" $$fpath); source $<; zcompile -cam $@'


main.zsh : libexec/main_header.sh $(wildcard lib/*.zsh)
	echo '#!/bin/zsh' > $@
	for file in $^; do awk 'NR > 1 { print }' < "$$file" >>$@ ; done


##
## Docs
DOCS_DIR=docs

$(BUILD_DIR)/dot-help: main.zsh $(BUILD_DIR)
	$(shell source $<; -dot-help > $@)

$(BUILD_DIR)/grep-fnc: $(BUILD_DIR)/dot-help
	awk '$$1 ~ "-dot" { print $$1 }' $< | grep -oE '\-[a-zA-Z-]*' > $@

$(DOCS_DIR)/azimuth.functions.md: $(BUILD_DIR)/grep-fnc docs/azimuth.awk main.zsh
	( cat $< | xargs -I{} awk -v fncname="{}" -f docs/azimuth.awk main.zsh ) > $@

%.1.md: %.header.md %.functions.md %.description.md %.footer.md
	cat $^ > $@

$(DOCS_DIR)/%.1: $(DOCS_DIR)/%.1.md
	pandoc $< -s -t man -o $@

$(MAN_INSTALL_DIR)/%.1 : $(DOCS_DIR)/%.1
	install -g admin -m 0664 $< $(MAN_INSTALL_DIR)
	gzip $@


##
## init.zsh: committed, generated from templates/init.zsh.tmpl. The .zwc is
## local only (it depends on the zsh version).
init.zsh : templates/init.zsh.tmpl libexec/azimuth
	libexec/azimuth gen init --template templates/init.zsh.tmpl > $@.tmp
	/bin/zsh -n $@.tmp
	mv $@.tmp $@
	/bin/zsh -fc 'zcompile -- $$1' _ $@

# Regenerate main.zsh and init.zsh into a temp dir and fail if they differ
# from the files in the tree. In CI the tree is the commit, so this fails
# when a committed generated file is stale. It also catches untracked
# files, which `git diff` would skip.
check-generated: SHELL:=/bin/zsh -f
check-generated: libexec/azimuth
	@tmp=$$(mktemp -d) && \
	  { echo '#!/bin/zsh'; for f in libexec/main_header.sh lib/*.zsh(on); do awk 'NR > 1 { print }' < "$$f"; done; } > $$tmp/main.zsh && \
	  libexec/azimuth gen init --template templates/init.zsh.tmpl > $$tmp/init.zsh && \
	  diff -u main.zsh $$tmp/main.zsh && diff -u init.zsh $$tmp/init.zsh; \
	  rc=$$?; rm -rf $$tmp; \
	  if [ $$rc -ne 0 ]; then echo "check-generated: run 'make main.zsh init.zsh' and commit the result" >&2; exit 1; fi; \
	  echo "check-generated: main.zsh and init.zsh are up to date"


##
## Rust binary (optional: every -dot-* stub falls back to zsh without it)
CARGO?=cargo
RUST_SRC:=$(shell find src -name '*.rs' -o -name Cargo.toml 2>/dev/null)

libexec/azimuth: $(RUST_SRC)
	$(CARGO) build --release --manifest-path src/Cargo.toml
	install -m 0755 src/target/release/azimuth $@

rust: SHELL:=/bin/zsh -f
rust: libexec/azimuth

rust-test: SHELL:=/bin/zsh -f
rust-test:
	$(CARGO) test --manifest-path src/Cargo.toml

# Release archive, as published by .github/workflows/release.yml. CI builds
# both architectures. Locally the default is the host target only, which
# needs no extra toolchains.
DIST_TARGETS?=$(shell rustc -vV 2>/dev/null | sed -n 's/^host: //p')
DIST_ASSET:=azimuth-macos-universal.tar.gz

dist: SHELL:=/bin/zsh -f
dist:
	rm -rf dist && mkdir -p dist
	for t in $(DIST_TARGETS); do $(CARGO) build --release --locked --manifest-path src/Cargo.toml --target $$t || exit 1; done
	lipo -create -output dist/azimuth $(foreach t,$(DIST_TARGETS),src/target/$(t)/release/azimuth)
	codesign --force --sign - dist/azimuth
	lipo -info dist/azimuth
	dist/azimuth --version
	tar -C dist -czf dist/$(DIST_ASSET) azimuth
	cd dist && shasum -a 256 $(DIST_ASSET) > $(DIST_ASSET).sha256


##
## Tests and benchmarks
##
## These targets run with a clean `zsh -f`, not the interactive SHELL above,
## so the user's own dotfiles don't leak into results.
CLEAN_SHELL:=/bin/zsh -f
IMPL?=zsh
TEST?=

test: SHELL:=$(CLEAN_SHELL)
test:
	IMPL=$(IMPL) TEST=$(TEST) zsh -f bench/test/run.zsh

VARIANT?=zsh
FIXTURE?=synth
BENCH_ARGS?=

bench: SHELL:=$(CLEAN_SHELL)
bench:
	zsh -f bench/run.zsh --variant $(VARIANT) --fixture $(FIXTURE) $(BENCH_ARGS)

# Every variant on both fixtures, plus the baseline with no .zwc files (a
# new machine). The real fixture uses APFS clones of ~/.dotfiles.
BENCH_FIXTURES?=synth real
bench-all: SHELL:=$(CLEAN_SHELL)
bench-all: libexec/azimuth main.zsh init.zsh
	for f in $(BENCH_FIXTURES); do \
	  for v in zsh zsh-opt gen gen-resolved gen-rust; do \
	    zsh -f bench/run.zsh --variant $$v --fixture $$f $(BENCH_ARGS) || exit 1; \
	  done; \
	done
	zsh -f bench/run.zsh --variant zsh --fixture synth --no-zwc $(BENCH_ARGS)
	zsh -f bench/compare.zsh --fixture synth --rounds 60
	if echo " $(BENCH_FIXTURES) " | grep -q ' real '; then zsh -f bench/compare.zsh --fixture real --rounds 40 && zsh -f bench/outside.zsh; fi

# docs/perf-report.md (gitignored) from bench/results. To see the format
# without running benchmarks: zsh bench/fixture/sample-results.zsh /tmp/s &&
# make report REPORT_RESULTS=/tmp/s
REPORT_RESULTS?=bench/results
report: SHELL:=$(CLEAN_SHELL)
report:
	zsh -f bench/report.zsh --results $(REPORT_RESULTS)


compile : main.zsh.zwc completions.zwc functions.zwc $(DOCS_DIR)/azimuth.1

install: $(MANPAGE_1)

clean : ; rm -f main.zsh main.zsh.zwc completions.zwc functions.zwc $(DOCS_DIR)/azimuth.1

ALWAYS: ;

.PHONY : compile install clean test bench bench-all report rust rust-test dist check-generated

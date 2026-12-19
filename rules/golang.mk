# Go

# The Go versions come from the tags .gitmodules pins src/golang-fips and
# src/golang-debian to, which Renovate moves; nothing else repeats them.
GOLANG_GITMODULES := $(abspath $(dir $(lastword $(MAKEFILE_LIST)))../.gitmodules)
GOLANG_FIPS_TAG := $(shell git config -f $(GOLANG_GITMODULES) submodule.src/golang-fips.branch)
GOLANG_DEBIAN_TAG := $(shell git config -f $(GOLANG_GITMODULES) submodule.src/golang-debian.branch)

GOLANG_MAIN_VERSION = 1.26
# go1.26.10-1-openssl-fips -> go1.26.10
GOLANGT_TAG := $(firstword $(subst -, ,$(GOLANG_FIPS_TAG)))
# debian/1.26.10-1 -> 1.26.10-1
GOLANG_VERSOIN := $(patsubst debian/%,%,$(GOLANG_DEBIAN_TAG))

ifeq ($(and $(GOLANG_FIPS_TAG),$(GOLANG_DEBIAN_TAG)),)
$(error .gitmodules must name a tag as the branch of both src/golang-fips and src/golang-debian)
endif
ifneq ($(patsubst go%,%,$(GOLANGT_TAG)),$(firstword $(subst -, ,$(GOLANG_VERSOIN))))
$(error src/golang-fips is at $(GOLANG_FIPS_TAG) but src/golang-debian is at $(GOLANG_DEBIAN_TAG); move both to the same Go release)
endif
ifneq ($(GOLANG_MAIN_VERSION),$(basename $(firstword $(subst -, ,$(GOLANG_VERSOIN)))))
$(error Go $(GOLANG_VERSOIN) is not a $(GOLANG_MAIN_VERSION) release; GOLANG_MAIN_VERSION and the Renovate allowedVersions move together)
endif
GOLANG_VERSOIN_FIPS = $(GOLANG_VERSOIN)+fips
GOLANG = golang-$(GOLANG_MAIN_VERSION)_$(GOLANG_VERSOIN_FIPS)_all.deb
$(GOLANG)_SRC_PATH = $(SRC_PATH)/golang
$(GOLANG)_MAKEFILE = Makefile
$(GOLANG)_DEPENDS = $(SYMCRYPT_OPENSSL)

MAIN_TARGETS += $(GOLANG)
$(GOLANG)_DERIVED_DEBS = golang-$(GOLANG_MAIN_VERSION)-src_$(GOLANG_VERSOIN_FIPS)_all.deb
$(GOLANG)_DERIVED_DEBS += golang-$(GOLANG_MAIN_VERSION)-go_$(GOLANG_VERSOIN_FIPS)_$(ARCH).deb
$(GOLANG)_DERIVED_DEBS += golang-$(GOLANG_MAIN_VERSION)-doc_$(GOLANG_VERSOIN_FIPS)_all.deb

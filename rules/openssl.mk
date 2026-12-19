# openssl

# The Debian version comes from the tag .gitmodules pins src/openssl to, which
# Renovate moves. Git tags can't hold "~", so Debian writes it as "_":
# debian/openssl-3.5.7-1_deb13u3 -> 3.5.7-1~deb13u3
OPENSSL_GITMODULES := $(abspath $(dir $(lastword $(MAKEFILE_LIST)))../.gitmodules)
OPENSSL_DEBIAN_TAG := $(shell git config -f $(OPENSSL_GITMODULES) submodule.src/openssl.branch)
ifeq ($(OPENSSL_DEBIAN_TAG),)
$(error .gitmodules must name a tag as the branch of src/openssl)
endif
OPENSSL_VERSION := $(subst _,~,$(patsubst debian/openssl-%,%,$(OPENSSL_DEBIAN_TAG)))
OPENSSL_VERSION_FIPS = $(OPENSSL_VERSION)+fips
OPENSSL = openssl_$(OPENSSL_VERSION_FIPS)_$(ARCH).deb
$(OPENSSL)_SRC_PATH = $(SRC_PATH)/openssl

MAIN_TARGETS += $(OPENSSL)
$(OPENSSL)_DERIVED_DEBS = libssl3t64_$(OPENSSL_VERSION_FIPS)_$(ARCH).deb
$(OPENSSL)_DERIVED_DEBS += libssl-dev_$(OPENSSL_VERSION_FIPS)_$(ARCH).deb
$(OPENSSL)_DERIVED_DEBS += openssl-dbgsym_$(OPENSSL_VERSION_FIPS)_$(ARCH).deb
$(OPENSSL)_DERIVED_DEBS += libssl3t64-dbgsym_$(OPENSSL_VERSION_FIPS)_$(ARCH).deb
$(OPENSSL)_DERIVED_DEBS += libssl-doc_$(OPENSSL_VERSION_FIPS)_all.deb

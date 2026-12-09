# SYMCRYPT_OPENSSL

# The release is the SymCrypt-OpenSSL tag .gitmodules pins src/SymCrypt-OpenSSL
# to, which Renovate moves together with src/SymCrypt: v1.11.3 -> 1.11.3.
# debian/control's Version is @SYMCRYPT_OPENSSL_RELEASE@, followed by a suffix
# such as -1 when the same release has to be rebuilt under a new version, as
# the FIPS bundle directory is named after it.
SYMCRYPT_GITMODULES := $(abspath $(dir $(lastword $(MAKEFILE_LIST)))../.gitmodules)
SYMCRYPT_OPENSSL_CONTROL := $(abspath $(dir $(lastword $(MAKEFILE_LIST)))../src/SymCrypt-OpenSSL-Debian/debian/control)
SYMCRYPT_TAG := $(shell git config -f $(SYMCRYPT_GITMODULES) submodule.src/SymCrypt.branch)
SYMCRYPT_OPENSSL_TAG := $(shell git config -f $(SYMCRYPT_GITMODULES) submodule.src/SymCrypt-OpenSSL.branch)
ifeq ($(and $(SYMCRYPT_TAG),$(SYMCRYPT_OPENSSL_TAG)),)
$(error .gitmodules must name a tag as the branch of both src/SymCrypt and src/SymCrypt-OpenSSL)
endif
SYMCRYPT_OPENSSL_RELEASE := $(patsubst v%,%,$(SYMCRYPT_OPENSSL_TAG))
SYMCRYPT_OPENSSL_CONTROL_VERSION := $(shell sed -n 's/^Version: //p' $(SYMCRYPT_OPENSSL_CONTROL))
ifeq ($(filter @SYMCRYPT_OPENSSL_RELEASE@%,$(SYMCRYPT_OPENSSL_CONTROL_VERSION)),)
$(error $(SYMCRYPT_OPENSSL_CONTROL) Version must start with @SYMCRYPT_OPENSSL_RELEASE@)
endif
SYMCRYPT_OPENSSL_VERSION := $(subst @SYMCRYPT_OPENSSL_RELEASE@,$(SYMCRYPT_OPENSSL_RELEASE),$(SYMCRYPT_OPENSSL_CONTROL_VERSION))
SYMCRYPT_OPENSSL = symcrypt-openssl_$(SYMCRYPT_OPENSSL_VERSION)_$(ARCH).deb
$(SYMCRYPT_OPENSSL)_SRC_PATH = $(SRC_PATH)/SymCrypt-OpenSSL-Debian
$(SYMCRYPT_OPENSSL)_MAKEFILE = Makefile

MAIN_TARGETS += $(SYMCRYPT_OPENSSL)

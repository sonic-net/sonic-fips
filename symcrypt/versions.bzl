"""Checks between the SymCrypt and SymCrypt-OpenSSL versions."""

def check_symcrypt_minimum(major, minor, minimum_major, minimum_minor):
    """Fails unless SymCrypt meets the minimum SymCrypt-OpenSSL names.

    SymCryptModuleInit aborts any process that loads the provider if
    SymCrypt's API (major) version differs from the minimum's, or its minor
    version is below the minimum's.
    """
    if major != minimum_major or int(minor) < int(minimum_minor):
        fail("SymCrypt %s.%s does not meet SymCrypt-OpenSSL's minimum %s.%s; move src/SymCrypt and src/SymCrypt-OpenSSL together" % (major, minor, minimum_major, minimum_minor))

# Shared by rpm-backup.sh and rpm-restore-check.sh. Prints the HMAC-SHA256 of a file.
# The key comes from the passphrase through PBKDF2 with its own salt, so it is not the encryption key.
# Without the passphrase nobody can change a backup and also produce a matching seal.
# The derived key is briefly visible in the process list of the NAS. It cannot decrypt anything.
seal() {
  seal_key="$(openssl enc -aes-256-cbc -pbkdf2 -iter 600000 -md sha256 -S 72706d2d6d616331 -P -pass "file:$RPM_PASSPHRASE_FILE" | sed -n 's/^key *= *//p')"
  [ "${#seal_key}" -eq 64 ] || { echo "RPM_SEAL_KEY_FAILED" >&2; return 1; }
  openssl dgst -sha256 -mac HMAC -macopt "hexkey:$seal_key" < "$1" | sed 's/^.*= *//'
}

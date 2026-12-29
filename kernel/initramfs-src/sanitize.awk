# Redact secrets from a text stream. Used on dmesg, uevent copies, and a
# final pass over collected text files. Does not invent values.
{
	# MAC addresses (colon or dash separated)
	gsub(/[0-9A-Fa-f][0-9A-Fa-f](:[0-9A-Fa-f][0-9A-Fa-f]){5}/, "REDACTED_MAC")
	gsub(/[0-9A-Fa-f][0-9A-Fa-f](-[0-9A-Fa-f][0-9A-Fa-f]){5}/, "REDACTED_MAC")
	# Common kernel / sysfs serial prints
	gsub(/[Ss]erial[Nn]umber[=:][[:space:]]*[^[:space:]]+/, "SerialNumber: REDACTED_SERIAL")
	gsub(/iSerial[=:][[:space:]]*[^[:space:]]+/, "iSerial: REDACTED_SERIAL")
	gsub(/[Ss]erial:[[:space:]]*0x[0-9A-Fa-f]+/, "serial: REDACTED_SERIAL")
	# eMMC/SD CID (32 hex digits, optional spaces)
	gsub(/[Cc][Ii][Dd]:[[:space:]]*[0-9A-Fa-f ]{16,}/, "cid: REDACTED_CID")
	# stable device secret (name and any following token)
	gsub(/stable[_-]?device[_-]?secret[^[:space:]]*/, "REDACTED_SECRET")
	# TPM / NV index blobs sometimes dumped as long hex after a keyword
	gsub(/[Tt][Pp][Mm][^[:space:]]*[[:space:]]+[0-9A-Fa-f]{16,}/, "TPM REDACTED")
	print
}

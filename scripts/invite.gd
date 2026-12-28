class_name Invite
extends RefCounted
## Makes the host reachable from the internet and turns the address into a short
## code. The router opens the port by itself (UPnP), so nobody sets anything up.

const ALPHABET := "0123456789ABCDEFGHJKMNPQRSTVWXYZ"   # no I, L, O, U
const LEASE := 14400                 # seconds; the router forgets it even if we crash
const TRIES := 4                     # routers often miss the first search

## code is "" when the router would not cooperate.
signal ready(code: String)

var _thread: Thread
var _upnp: UPNP
var _port := 0


func open(port: int) -> void:
	_port = port
	_thread = Thread.new()
	_thread.start(_open)


func _open() -> void:
	var code := ""
	for i in TRIES:
		var u := UPNP.new()
		u.discover(1500)
		if u.get_device_count() == 0:
			continue
		var gateway := u.get_gateway()
		if gateway == null or not gateway.is_valid_gateway():
			continue
		var address := u.query_external_address()
		if not is_public(address):
			break                    # the provider shares addresses; no port can help
		var result := u.add_port_mapping(_port, _port, "Proximity Sandbox", "UDP", LEASE)
		if result != UPNP.UPNP_RESULT_SUCCESS:
			result = u.add_port_mapping(_port, _port, "Proximity Sandbox", "UDP", 0)
		if result == UPNP.UPNP_RESULT_SUCCESS:
			_upnp = u
			code = encode(address)
		break
	ready.emit.call_deferred(code)


## Wait for the search if it is still running, then shut the port again.
func close() -> void:
	if _thread != null:
		_thread.wait_to_finish()
		_thread = null
	if _upnp != null:
		_upnp.delete_port_mapping(_port, "UDP")
		_upnp = null


static func is_public(address: String) -> bool:
	if not address.is_valid_ip_address() or address.contains(":"):
		return false
	var a := address.get_slice(".", 0).to_int()
	var b := address.get_slice(".", 1).to_int()
	return not (a in [0, 10, 127] or a >= 224 or (a == 192 and b == 168) or (a == 169 and b == 254)
			or (a == 172 and b >= 16 and b < 32) or (a == 100 and b >= 64 and b < 128))


# --- codes: 4 address bytes and a check byte, as 8 characters -----------------

static func encode(address: String) -> String:
	var n := 0
	for part in address.split("."):
		n = n << 8 | part.to_int()
	n = n << 8 | _check(n)
	var code := ""
	for i in 8:
		code = ALPHABET[n & 31] + code
		n >>= 5
	return code.insert(4, "-")


## The address, or "" if this isn't a valid code.
static func decode(code: String) -> String:
	var c := code.to_upper().replace("-", "").replace(" ", "").replace("O", "0").replace("I", "1").replace("L", "1")
	if c.length() != 8:
		return ""
	var n := 0
	for ch in c:
		var v := ALPHABET.find(ch)
		if v < 0:
			return ""
		n = n << 5 | v
	var ip := n >> 8
	if _check(ip) != n & 255:
		return ""
	return "%d.%d.%d.%d" % [ip >> 24, ip >> 16 & 255, ip >> 8 & 255, ip & 255]


static func _check(ip: int) -> int:
	return ip % 251                  # prime, so any single wrong character is caught

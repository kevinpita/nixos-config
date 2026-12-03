cli=$1 username=$2 port=$3
shift 3

known=$(node "$cli" environment list --json)
failed=0
for server in "$@"; do
	name=${server%%.*}
	if jq -e --arg name "$name" --arg endpoint "ws://$server:$port" '
		any(.result.environments[]; .name == $name or any(.endpoints[]; .endpoint == $endpoint))
	' <<<"$known" >/dev/null; then
		continue
	fi

	if ! nc -z -w 5 "$server" "$port"; then
		printf 'Orca is not reachable on %s:%s\n' "$server" "$port" >&2
		failed=1
		continue
	fi

	# Add the link to Node's argv in memory, not to the OS command line.
	if ssh -o BatchMode=yes -o ConnectTimeout=8 -o StrictHostKeyChecking=accept-new \
		-o ServerAliveInterval=5 -o ServerAliveCountMax=2 -l "$username" "$server" \
		"/run/current-system/sw/bin/orca-ide pair --address '$server' --json" |
		jq -er '.result | select(.available) | .pairingUrl' |
		node -e '
			const code = require("node:fs").readFileSync(0, "utf8").trim();
			if (!code) process.exit(1);
			process.argv.push("--pairing-code", code);
			require("node:module").runMain();
		' -- "$cli" environment add --name "$name" --json >/dev/null 2>&1; then
		printf 'Paired Orca with %s\n' "$name"
	else
		printf 'Could not pair Orca with %s\n' "$server" >&2
		failed=1
	fi
done
exit "$failed"

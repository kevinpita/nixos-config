# Compare the live Orca configuration with orca/settings.json, or copy it there.
# Usage: orca-settings diff|capture|sync
# diff and capture read the profile database; capture also commits changes to
# orca/settings.json. sync reads {settings, ui} from stdin; the Orca startup
# hook runs it after each configuration change.
# The Nix wrapper sets $repo to the checkout of this repository.
# The filter drops state: accounts, IDs, caches, history, dismissed notices,
# window geometry and migration flags. Everything else is configuration.
mode=${1:-}
database="${XDG_CONFIG_HOME:-$HOME/.config}/orca/profiles/local-default/profile-state.db"
managed="$repo/orca/settings.json"

if [[ $mode != diff && $mode != capture && $mode != sync ]]; then
	printf 'Usage: orca-settings diff|capture|sync\n' >&2
	exit 2
fi

document() {
	sqlite3 "file:$database?mode=ro" \
		"select payload from profile_state_documents where domain = '$1'"
}

if [[ $mode == sync ]]; then
	snapshot=$(cat)
elif [[ -f $database ]]; then
	snapshot=$(jq -n --argjson settings "$(document settings)" --argjson ui "$(document ui)" \
		'{settings: $settings, ui: $ui}')
else
	printf 'No Orca profile database at %s\n' "$database" >&2
	exit 1
fi

state=(
	# Accounts, secrets and per-machine identity.
	'^settings\.(active(Claude|Codex)ManagedAccountId\w*|(claude|codex)ManagedAccounts|activeRuntimeEnvironmentId|opencodeSessionCookie|opencodeWorkspaceId|minimaxGroupId)(\.|$)'
	'^settings\.telemetry\.(?!optedIn$)'
	'^settings\.voice\.openAiApiKeyConfigured$'
	# Model lists that Orca discovers, and choices keyed by a runtime ID.
	'^settings\.(commitMessageAi|sourceControlAi)\.(.+\.)?(discovered\w*|selectedModelByAgentByHost)(\.|$)'
	# History and selections that point to repos, devices or folders.
	'^settings\.(githubProjects|workspaceDirHistory|floatingTerminalTrustedCwds|defaultRepoSelection|defaultLinearTeamSelection|mobileEmulatorDefaultDeviceUdid)(\.|$)'
	'^ui\.(lastActive\w*|activeView|rightSidebarOpen|manualRepoOrder|collapsedGroups|\w*FilterRepoIds|filterRepoIds|\w*VisibleHostIds|visibleWorkspaceHostIds|workspaceHostOrder|trustedOrcaHooks|workspaceCleanup|browserKagiSessionLink)(\.|$)'
	'^ui\.\w*(ByWorktree|ByPaneKey|DismissedRepoIds)(\.|$)'
	# Window geometry, notices, tours and update checks.
	'^ui\.(window\w*|featureTipsSeenIds|featureInteractions|contextualTours\w*|lastUpdateCheckAt|starNag\w*|setupGuide\w*|dismissed\w*Version)(\.|$)'
	'^ui\.\w*(Dismissed|NoticeSeen|NoticeShown|NoticePending|HintHidden)$'
	# One-time migration and default flags.
	'^(settings|ui)\._'
	'^settings\.\w*(Migrated|MigrationApplied|MigratedFromExperimental|Defaulted(On|Off|For|To)\w*|KeybindingSeed|Prompted|Offer|SuggestionShown|SuggestionDismissed|CardHidden)$'
)
pattern=$(IFS='|' && printf '%s' "${state[*]}")

live=$(
	jq --sort-keys --indent 2 --arg state "$pattern" \
		'{settings, ui} | delpaths([paths | select(map(tostring) | join(".") | test($state))])' \
		<<<"$snapshot"
)

if [[ $mode != diff ]]; then
	# Write only a real change, so the file keeps its mtime otherwise.
	if ! cmp -s "$managed" <(printf '%s\n' "$live"); then
		tmp=$(mktemp "$managed.XXXXXX")
		printf '%s\n' "$live" >"$tmp"
		chmod 644 "$tmp"
		mv -- "$tmp" "$managed"
	fi
	if [[ $mode == capture ]]; then
		status=0
		git -C "$repo" diff --quiet --no-ext-diff HEAD -- orca/settings.json || status=$?
		if ((status == 1)); then
			git -C "$repo" commit --only -m 'chore(orca): update settings' -- orca/settings.json
		elif ((status != 0)); then
			exit "$status"
		fi
	fi
	exit 0
fi
diff -u --label orca/settings.json --label live "$managed" <(printf '%s\n' "$live")

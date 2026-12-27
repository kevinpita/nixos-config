# The Nix wrapper sets repo and role. The desktop hook sends {settings, ui} to sync on stdin.
mode=${1:-}

document() {
	sqlite3 "file:$1?mode=ro" \
		"select payload from profile_state_documents where domain = '$2'"
}

desktop_settings() {
	local database="${XDG_CONFIG_HOME:-$HOME/.config}/orca/profiles/local-default/profile-state.db"
	local snapshot pattern
	if [[ $mode == sync ]]; then
		snapshot=$(cat)
	elif [[ -f $database ]]; then
		snapshot=$(jq -n --argjson settings "$(document "$database" settings)" --argjson ui "$(document "$database" ui)" \
			'{settings: $settings, ui: $ui}')
	else
		printf 'No Orca profile database at %s\n' "$database" >&2
		return 1
	fi

	local state=(
		# Accounts, secrets and per-machine identity.
		'^settings\.(active(Claude|Codex)ManagedAccountId\w*|(claude|codex)ManagedAccounts|activeRuntimeEnvironmentId|opencodeSessionCookie|opencodeWorkspaceId|minimaxGroupId)(\.|$)'
		'^settings\.telemetry\.(?!optedIn$)'
		'^settings\.voice\.openAiApiKeyConfigured$'
		# Model lists that Orca discovers, and choices keyed by a runtime ID.
		'^settings\.(commitMessageAi|sourceControlAi)\.(.+\.)?(discovered\w*|selectedModelByAgentByHost)(\.|$)'
		# History and selections that point to repos, devices or folders.
		'^settings\.(githubProjects|workspaceDirHistory|floatingTerminalTrustedCwds|defaultRepoSelection|defaultLinearTeamSelection|mobileEmulatorDefaultDeviceUdid)(\.|$)'
		'^ui\.(lastActive\w*|activeView|manualRepoOrder|collapsedGroups|\w*FilterRepoIds|filterRepoIds|\w*VisibleHostIds|visibleWorkspaceHostIds|workspaceHostOrder|trustedOrcaHooks|workspaceCleanup|browserKagiSessionLink|activityMarkSeeds)(\.|$)'
		'^ui\.(automationHostFilter|workspaceHostScope|botChatFolds|rightSidebarTab|rightSidebarExplorerView)(\.|$)'
		'^ui\.\w*(ByWorktree|ByPaneKey|DismissedRepoIds)(\.|$)'
		# Window geometry, notices, tours and update checks.
		'^ui\.(sidebarOpen|rightSidebarOpen|sidebarWidth|rightSidebarWidth|combinedDiffFileTreeWidth|markdownTocPanelWidth|workspaceBoardColumnWidth)$'
		'^ui\.(window\w*|featureTipsSeenIds|featureInteractions|contextualTours\w*|lastUpdateCheckAt|starNag\w*|setupGuide\w*|dismissed\w*Version)(\.|$)'
		'^ui\.\w*(Dismissed|IntroSeen|NoticeSeen|NoticeShown|NoticePending|HintHidden)$'
		# One-time migration and default flags.
		'^settings\.experimentalNativeChat$'
		'^(settings|ui)\._'
		'^settings\.\w*(Migrated|MigrationApplied|MigratedFromExperimental|MigratedToAppWorkspace|NoticeEligible|Defaulted(On|Off|For|To)\w*|KeybindingSeed|Prompted|Offer|SuggestionShown|SuggestionDismissed|CardHidden)$'
	)
	pattern=$(IFS='|' && printf '%s' "${state[*]}")

	jq --sort-keys --indent 2 --arg state "$pattern" \
		'{settings, ui} | delpaths([paths | select(map(tostring) | join(".") | test($state))])' \
		<<<"$snapshot"
}

case "$role:$mode" in
	desktop:diff | desktop:capture | desktop:sync)
		file=orca/settings.json
		live=$(desktop_settings)
		;;
	server:diff | server:capture)
		file=orca/server-settings.json
		live=$(export_server_settings)
		;;
	*)
		usage='diff|capture'
		if [[ $role == desktop ]]; then usage+='|sync'; fi
		printf 'Usage: orca-settings %s\n' "$usage" >&2
		exit 2
		;;
esac

managed="$repo/$file"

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
		git -C "$repo" diff --quiet --no-ext-diff HEAD -- "$file" || status=$?
		if ((status == 1)); then
			git -C "$repo" commit --only -m 'chore(orca): update settings' -- "$file"
		elif ((status != 0)); then
			exit "$status"
		fi
	fi
	exit 0
fi
diff -u --label "$file" --label live "$managed" <(printf '%s\n' "$live")

# Build and activate the current host from this checkout.
switch:
  "{{justfile_directory()}}/scripts/sudo-first.sh" nh os switch "{{justfile_directory()}}"

# Build and select the configuration for the next boot without activating it now.
boot:
  "{{justfile_directory()}}/scripts/sudo-first.sh" nh os boot "{{justfile_directory()}}"

# Evaluate every host and run the flake checks with the real private inputs.
check *args:
  "{{justfile_directory()}}/scripts/check.sh" "{{justfile_directory()}}" {{args}}

# Compare manual pins with the locked nixpkgs and upstream.
pins:
  "{{justfile_directory()}}/scripts/pins.sh"

# Render nix-topology network and host diagrams into docs/diagrams/.
topology:
  out=$(nix build --no-link --print-out-paths "{{justfile_directory()}}#topology.x86_64-linux.config.output") && \
  install -m 0644 "$out/main.svg" "{{justfile_directory()}}/docs/diagrams/topology-main.svg" && \
  install -m 0644 "$out/network.svg" "{{justfile_directory()}}/docs/diagrams/topology-network.svg"

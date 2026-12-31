# Entry point for the shared recipes, see README.md
import 'secrets.just'
import 'hosts.just'

# Recipes that run just again from a copy of the config still find this folder
export INTRODUS_JUST := source_directory()

export HELPERS_PATH := source_directory() + "/../pkgs/introdus-helpers/helpers.sh"

# Runs commands on a host, over ssh or directly when it's this machine
export HOST_RUN_PATH := source_directory() + "/../pkgs/introdus-helpers/host-run.sh"

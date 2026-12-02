# Use Fish's embedded stock cd so zoxide retains directory history and
# skips the auto-list wrapper defined in utils.fish.
if not test -r "$__fish_data_dir/functions/cd.fish"; and not functions -q __zoxide_cd_internal
    status get-file functions/cd.fish | string replace -r '^function cd\s' 'function __zoxide_cd_internal ' | source
end
zoxide init fish | source

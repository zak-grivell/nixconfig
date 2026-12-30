function codex
    if set -q REX_BLOCK[1]; and test -n "$REX_BLOCK"; and not contains -- --no-daemon $argv; and not string match -qr '^--remote(=|$)' -- $argv
        command codex --no-daemon $argv
    else
        command codex $argv
    end
end

# rice и прочее из install.sh лежит в ~/.local/bin, а Arch его в PATH не кладёт
fish_add_path -g ~/.local/bin

if status is-interactive
    # Кэшируем сгенерированные init-скрипты (пересобираются при смене реального пути бинарника или обновлении):
    # убирает 3–4 синхронных форка при каждом открытии терминала; заголовок # <real_path> чинит и NixOS (mtime = 1970)
    function _glyph_cache_init -a name bin
        set -l bin_path (command -s $bin 2>/dev/null)
        test -n "$bin_path"; or return
        set -l real (path resolve -- $bin_path)
        set -l cache_dir (test -n "$XDG_CACHE_HOME"; and echo "$XDG_CACHE_HOME/fish"; or echo "$HOME/.cache/fish")
        set -l cache "$cache_dir/$name.fish"
        set -l stale 1
        if test -s "$cache"; and not test "$bin_path" -nt "$cache"
            read -l hdr < "$cache"
            test "$hdr" = "# $real"; and set stale 0
        end
        if test "$stale" -eq 1
            mkdir -p "$cache_dir"
            set -l tmp "$cache.$fish_pid.tmp"
            if begin; printf '# %s\n' "$real"; and $bin_path $argv[3..]; end > "$tmp" 2>/dev/null
                mv -f "$tmp" "$cache"
            else
                rm -f "$tmp"
                return
            end
        end
        source "$cache"
    end

    # Starship custom prompt (--print-full-init без двойного форка-заглушки)
    _glyph_cache_init starship starship init fish --print-full-init

    # Direnv + Zoxide
    _glyph_cache_init direnv direnv hook fish
    _glyph_cache_init zoxide zoxide init fish --cmd cd
    functions --erase _glyph_cache_init

    # Better ls
    command -v eza &> /dev/null && alias ls='eza --icons --group-directories-first -1'

    # cava точками, как Glyph Matrix (~/.config/cava/dots); обычные столбики — command cava
    command -v cava &> /dev/null && alias cava ~/.config/cava/dots

    # Abbrs
    abbr lg 'lazygit'
    abbr gd 'git diff'
    abbr ga 'git add .'
    abbr gc 'git commit -am'
    abbr gl 'git log'
    abbr gs 'git status'
    abbr gst 'git stash'
    abbr gsp 'git stash pop'
    abbr gp 'git push'
    abbr gpl 'git pull'
    abbr gsw 'git switch'
    abbr gsm 'git switch main'
    abbr gb 'git branch'
    abbr gbd 'git branch -d'
    abbr gco 'git checkout'
    abbr gsh 'git show'

    abbr l 'ls'
    abbr ll 'ls -l'
    abbr la 'ls -a'
    abbr lla 'ls -la'

    # For jumping between prompts in foot terminal (fish 4+ и kitty шлют OSC 133;A сами)
    if test "$TERM" = foot
        function mark_prompt_start --on-event fish_prompt
            echo -en "\e]133;A\e\\"
        end
    end
end

#!/bin/sh
#
#	ai-integrate-v2
#	a script that integrates appimages into the system
#	it uses pkgforge's squishy under the hood.
#
#
set -eu

if [ "${AI_INTEGRATE_DEBUG:-}" = 1 ]; then
	set -x
fi

_prog="${0##*/}"
_bin_dir="${XDG_BIN_HOME:-$HOME/.local/bin}"
_arch="${ARCH:-$(uname -m)}"
_squishy="squishy"
_squishy_repo="pkgforge/squishy"
_squishy_cache="${XDG_CACHE_HOME:-$HOME/.cache}/appimage-integrate"

_err_msg() {
	>&2 printf '(\033[31mERR\033[0m)%s\n' " $*"
}

_inf_msg() {
	printf '(\033[34mINF\033[0m)%s\n' " $*"
}

_suc_msg() {
	printf '(\033[32mSUC\033[0m)%s\n' " $*"
}

_squishy_arch() {
	case "$_arch" in
		amd64|x86_64) printf 'x86_64\n'
			;;
		arm64|aarch64) printf 'aarch64\n'
			;;
	esac
}

_is_elf() {
	case "$(head -c 4 "$1" 2>/dev/null)" in
		*ELF*) return 0
			;;
	esac 2>/dev/null
	return 1
}

_is_png() {
	_file="$1"
	[ -f "$_file" ] || return 1
	case "$(file -b --mime-type "$_file" 2>/dev/null)" in
		image/png) return 0
			;;
		*) return 1
			;;
	esac
}

_is_svg() {
	_file="$1"
	[ -f "$_file" ] || return 1
	case "$(file -b --mime-type "$_file" 2>/dev/null)" in
		image/svg+xml) return 0
			;;
		*) return 1
			;;
	esac
}

_check_icon() {
	_icon="$1"
	if _is_png "$_icon"; then
		printf 'png\n'
		return 0
	elif _is_svg "$_icon"; then
		printf 'svg\n'
		return 0
	else
		_err_msg "The icon is not in png or svg format."
		return 1
	fi
}

_is_cmd() {
	for cmd do
		command -v "$cmd" 1>/dev/null || return 1
	done
	return 0
}

_download() {
	if _is_cmd "wget"; then
		_download_command="wget"
		set -- -qO "$@"
	elif _is_cmd "curl"; then
		_download_command="curl"
		set -- -Lso "$@"
	else
		_err_msg "Curl and wget not found."
		return 1
	fi
	_count=0
	while [ "$_count" -lt 5 ]; do
		if "$_download_command" "$@"; then
			return 0
		else
			_status=$?
			_err_msg "Download command exited with $_status, trying again."
		fi
		_count=$(( _count + 1 ))
		sleep 5
	done
	_err_msg "Failed to download 5 times."
	return 1
}

_download_squishy() {
	_arch="$(_squishy_arch)" || return 1
	_dest="$_squishy_cache/squishy-$_arch"
	_tmp="$_dest.tmp.$$"
	_url="https://github.com/$_squishy_repo/releases/latest/download/squishy-$_arch-linux"
	
	if ! mkdir -p "$_squishy_cache"; then
		_err_msg "Can't create $_squishy_cache directory."
		return 1
	fi
	
	_download "$_tmp" "$_url"
	chmod 0755 "$_tmp"
	if ! _is_elf "$_tmp"; then
		_err_msg "Downloaded file doesn't seem to be an ELF binary."
		return 1
	fi
	if ! mv -f "$_tmp" "$_dest"; then
		_err_msg "Can't move the file to $_dest."
		return 1
	fi
	printf '%s\n' "$_dest"
}

_ensure_squishy() {
	command -v "$_squishy" 2>&1 >/dev/null && return 0
	_downloaded="$(_download_squishy)" || return 1
	_squishy="$_downloaded"
	return 0
}

_help() {
	cat <<EOF

[Info]: $_prog -- a script meant to integrate appimages into the system.

[Usage]: $_prog </path/to/appimage>

[Options]:
	
	--help, -H, -h			Show this message.
	--system				Integrate the appimage systemwide.
	-x </path/to/squishy>	Squishy binary to use (default: $_squishy)

EOF
exit "${1:-0}"
}

_cleanup() {
	rm -rf "$_work_root"
}

_process_input() {
	_ensure_squishy;
	
	if [ "$_system" = 1 ]; then
		_data_root="/usr/local/share"
	else
		_data_root="${XDG_DATA_HOME:-$HOME/.local/share}"
	fi
	_app_dir="$_data_root/applications"
	_icon_dir="$_data_root/icons/hicolor"
	if ! _work_root="$(mktemp -d "${TMPDIR:-/tmp}/${_prog}.XXXXXX")"; then
		_err_msg "_work_root: mktemp failed."
		return 1
	fi
	trap _cleanup INT TERM EXIT
}

# https://github.com/dylanaraps/pure-sh-bible
dirname() {
    # Usage: dirname "path"
    dir="${1:-.}"
    dir="${dir%%"${dir##*[!/]}"}"
    [ "${dir##*/*}" ] && dir=.
    dir="${dir%/*}"
    dir="${dir%%"${dir##*[!/]}"}"
    printf '%s\n' "${dir:-/}"
}

basename() {
    # Usage: basename "path" ["suffix"]
    dir="${1%"${1##*[!/]}"}"
    dir="${dir##*/}"
    dir="${dir%"${2:-}"}"
    printf '%s\n' "${dir:-/}"
}

_readlink() (	
	if [ "${1:-}" = '-f' ] && [ -n "${2:-}" ]; then
		_target="$2"
	else
		_target="${1:-}"
	fi	
	if [ -e "$_target" ]; then
		if [ -d "$_target" ]; then
			cd -P "$_target" && pwd -P
		else
			_dir="$(dirname "$_target")"
			_base="$(basename "$_target")"
			cd -P "$_dir" && printf '%s/%s\n' "$(pwd -P)" "$_base"
		fi
		return 0;
	fi 	
	command readlink "$@"
)

_set_squishy() {
	if [ -z "${1:-}" ]; then
		_err_msg "Please provide a path to squishy binary."
		exit 1
	fi
	_squishy_path="$1"
	if [ ! -x "$_squishy_path" ] || [ ! -f "$_squishy_path" ]; then
		_err_msg "The provided path doesn't look like an executable."
		return 1
	fi
	_squishy_path="$(_readlink -f "$_squishy_path")"
	_inf_msg "Setting squishy path to $_squishy_path"
	_squishy="$_squishy_path"
}

_parse_arguments() {
	[ $# -eq 0 ] && _help 1;
	while [ $# -gt 0 ]; do
		case "$1" in
			--help|-H|-h) _help 0;
				;;
			--system) _system=1;
				;;
			-x) shift; _set_squishy "${1:-}";
				;;
			-*) _err_msg "Unknown option: $1"; _help 1;
				;;
			*) _inf_msg "I heh'd"
				;;
		esac
		shift;
	done
}

_parse_arguments "$@";
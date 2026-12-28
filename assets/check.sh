set -eu
if ! command -v base64 >/dev/null 2>&1; then
  printf '[labrig] ERROR: base64 is required on the target playground to run labrig check.\n' >&2
  exit 1
fi
norm_path() {
  _p="$1"
  while :; do
    case "$_p" in
      *//*) _p="${_p%%//*}/${_p#*//}" ;;
      *) break ;;
    esac
  done
  while [ "${#_p}" -gt 1 ]; do
    case "$_p" in
      */) _p="${_p%/}" ;;
      *) break ;;
    esac
  done
  printf '%s' "$_p"
}
mise_data="$(norm_path "${MISE_DATA_DIR:-${XDG_DATA_HOME:-$HOME/.local/share}/mise}")"
data_shims="$(norm_path "$mise_data/shims")"
default_mise="$(norm_path "$HOME/.local/share/mise")"
default_shims="$(norm_path "$default_mise/shims")"
custom_shims=""
if [ -n "${MISE_SHIMS_DIR:-}" ]; then
  custom_shims="$(norm_path "$MISE_SHIMS_DIR")"
fi
clean_path=""
old_ifs="$IFS"
IFS=':'
set -f
for _d in "$HOME/.local/bin" $PATH; do
  [ -z "$_d" ] && continue
  _nd="$(norm_path "$_d")"
  case "$_nd" in
    "$data_shims"|"$default_shims") continue ;;
  esac
  if [ -n "$custom_shims" ] && [ "$_nd" = "$custom_shims" ]; then
    continue
  fi
  if [ -z "$clean_path" ]; then
    clean_path="$_nd"
  else
    clean_path="$clean_path:$_nd"
  fi
done
set +f
IFS="$old_ifs"
mise_bin="$(PATH="$clean_path" command -v mise 2>/dev/null || true)"
case "$mise_bin" in
  */*) [ -x "$mise_bin" ] || mise_bin="" ;;
  *) mise_bin="" ;;
esac
printf 'META|mise|%s\n' "${mise_bin:-missing}"
cfg_home="$(norm_path "${XDG_CONFIG_HOME:-$HOME/.config}")"
mise_cfg="$(norm_path "${MISE_CONFIG_DIR:-$cfg_home/mise}")"
conf_file="$mise_cfg/conf.d/labrig.toml"
if [ -f "$conf_file" ]; then printf 'META|conf|present|%s\n' "$conf_file"; else printf 'META|conf|missing|%s\n' "$conf_file"; fi
alias_file="$cfg_home/labrig/kube_aliases.sh"
if [ -f "$alias_file" ]; then printf 'META|aliases|present|%s\n' "$alias_file"; else printf 'META|aliases|missing|%s\n' "$alias_file"; fi
_specs="$(printf '%s' '@SPECS@' | base64 -d)" || exit 1
printf '%s\n' "$_specs" | while IFS='|' read -r bin prof; do
  [ -z "$bin" ] && continue
  resolved="$(PATH="$clean_path" command -v "$bin" 2>/dev/null || true)"
  case "$resolved" in
    */*)
      resolved="$(norm_path "$resolved")"
      [ -x "$resolved" ] || resolved=""
      ;;
    *) resolved="" ;;
  esac
  if [ -z "$resolved" ] && [ -n "$mise_bin" ]; then
    actual="$("$mise_bin" which "$bin" 2>/dev/null | head -n 1 || true)"
    case "$actual" in
      */*) actual="$(norm_path "$actual")" ;;
      *) actual="" ;;
    esac
    case "$actual" in
      "$data_shims"/*|"$default_shims"/*) actual="" ;;
      */*)
        if [ -n "$custom_shims" ]; then
          case "$actual" in "$custom_shims"/*) actual="" ;; esac
        fi
        [ -n "$actual" ] && [ -x "$actual" ] || actual=""
        ;;
      *) actual="" ;;
    esac
    resolved="$actual"
  fi
  if [ -z "$resolved" ]; then
    printf 'TOOL|%s|%s|missing|-|-\n' "$bin" "$prof"
  else
    case "$resolved" in
      "$mise_data"/*|"$default_mise"/*) src=mise ;;
      *) src=system ;;
    esac
    printf 'TOOL|%s|%s|installed|%s|%s\n' "$bin" "$prof" "$src" "$resolved"
  fi
done

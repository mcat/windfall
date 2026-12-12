import Foundation

extension VMLibrary {
    /// `wf_snap`: the VM side of ``VMSnapshot``. It walks a tree with zsh's
    /// `zstat -L` (no link is followed), hashes regular files with
    /// `/sbin/sha256`, and prints what ``TreeSnapshot`` records for each
    /// entry, so the host compares VM runs with the same ``TreeDiff``.
    static let snapshotFunctions = #"""
    # Snapshot records of ROOT without the relative paths given after it:
    # path, type, size, mode (octal), sha256, note and link target, each
    # ended by a NUL, as TreeSnapshot reads them on the host.
    wf_snap() {
      typeset -gA WF_SKIP
      typeset -gi WF_COUNT=0 WF_TRUNC=0
      WF_SKIP=()
      local root=$1 e
      shift
      for e in "$@"; do WF_SKIP[$e]=1; done
      wf_snap_item $root . 0
    }

    wf_snap_item() {
      local abs=$1 rel=$2 depth=$3
      local -A st
      zstat -L -H st -- $abs 2>/dev/null || return 0
      if (( WF_COUNT >= 100000 )); then WF_TRUNC=1; return 0; fi
      (( WF_COUNT++ ))
      local fmt=$(( st[mode] & 8#170000 )) type=other size=$st[size] hash= note= target= child name
      local -a names
      case $fmt in
        ($((8#100000)))
          type=file
          if (( size > 64 * 1024 * 1024 )); then
            note="too large to hash"
          else
            hash=$(/sbin/sha256 -q $abs 2>/dev/null) || hash=
            [[ -n $hash ]] || note=unreadable
          fi ;;
        ($((8#040000))) type=directory size=0 ;;
        ($((8#120000))) type=symlink target=$st[link]; hash=$(print -rn -- $target | /sbin/sha256 -q) ;;
        ($((8#010000))) type=fifo size=0 ;;
        ($((8#140000))) type=socket size=0 ;;
      esac
      if [[ $type == directory ]]; then
        if (( depth >= 96 )); then
          note="too deep"; WF_TRUNC=1
        elif [[ ! -r $abs ]]; then
          note=unlisted
        fi
      fi
      printf '%s\0%s\0%s\0%o\0%s\0%s\0%s\0' $rel $type $size $(( st[mode] & 8#7777 )) "$hash" "$note" "$target"
      [[ $type == directory && -z $note ]] || return 0
      names=( $abs/*(DN:t) )
      for name in $names; do
        if [[ $rel == . ]]; then child=$name; else child=$rel/$name; fi
        [[ -n ${WF_SKIP[$child]-} ]] && continue
        wf_snap_item $abs/$name $child $(( depth + 1 ))
      done
    }

    # A snapshot section: the records in base64, then a line saying whether it was cut short.
    wf_snap_section() {
      local name=$1 file=$WF/snap.bin
      shift
      wf_snap "$@" > $file
      wf_section $name
      /usr/bin/base64 < $file
      wf_section $name-truncated
      print -r -- $WF_TRUNC
    }
    """#
}

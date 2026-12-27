# Sourced by block-dangerous-commands.sh when its pre-match finds a Bash call that this check reads.
# stamp_check "$cmd": 0 passes, 1 sets or clears CLAUDE_CODE_SESSION_ID, 2 names it or a setter's name in a form the check cannot read, 3 runs read-back.py other than as one plain call,
# 4 is longer than the check reads. stamp_check_timed returns the same codes and 4 when the check runs out of its time budget.
STAMP=CLAUDE_CODE_SESSION_ID
STAMP_WRAPPERS=' command builtin exec nice nohup timeout time stdbuf sudo arch '
STAMP_SETTERS=' env export declare typeset local readonly unset read printf mapfile readarray getopts let for select '
STAMP_INLINE=' bash sh zsh dash ksh eval source . trap alias python python3 perl ruby node xargs find '
READBACK_PLAIN='^python3 -I ([^][ ;&|<>$`(){}\\"'\'']+/scripts/read-back[.]py|'\''[^'\'']+/scripts/read-back[.]py'\'')( --outcomes| --scratchpad '\''[^'\'']+'\''| --scratchpad [^][ ;&|<>$`(){}\\"'\'']+| --all| --limit [0-9]+)*$'
STAMP_ASSIGN_RE='(^|[^A-Za-z0-9_])CLAUDE_CODE_SESSION_ID([+]?=|\[)|[{]CLAUDE_CODE_SESSION_ID:='
STAMP_BARE_RE='(^|^[{]|[^${]|[^$][{])CLAUDE_CODE_SESSION_ID'
STAMP_ARITH_RE='\(\(|\$\[|\[\[|[A-Za-z0-9_]\['
STAMP_WORD_ASSIGN_RE='^([A-Za-z_][A-Za-z0-9_]*)([+]?=|\[)'
STAMP_PLAIN_RE='^[A-Za-z0-9_./+:@%,=-]+$'
STAMP_PY_RE='^python(3(\.[0-9]+)?)?$'
STAMP_REDIR_RE='^[0-9]*[<>]'
STAMP_REDIR_OP_RE='^[0-9]*[<>]+-?$'
STAMP_UQ_RE='^([^'\''"\\]*)(['\''"\\])(.*)$'
STAMP_SQ_RE='^([^'\'']*)'\''(.*)$'
STAMP_AQ_RE='^(([^'\''\\]|\\.)*)'\''(.*)$'
STAMP_DQ_RE='^(([^"\\]|\\.)*)"(.*)$'
STAMP_HD_RE='^(-?)[[:space:]]*(\\?)(['\''"]?)([A-Za-z0-9_.-]+)'
STAMP_CASE_RE=$'^(&?[[:space:]]*[(]?)([^\n\002&|()`$<>]*([|][^\n\002&|()`$<>]*)*)[)]'
STAMP_ESC_RE='^([^\\]*)\\(.)(.*)$'
STAMP_SEPS=$'\n;|&()`'
# Size bounds that keep the check well inside the hook's timeout under bash 3.2: the whole text, the text outside here-document bodies
# and one line of it. A larger command returns 4.
STAMP_MAX_ALL=262144 STAMP_MAX_CODE=4096 STAMP_MAX_LINE=4096
# Seconds of wall time the check may take, well inside the 10 second timeout that hooks.json gives the hook.
STAMP_BUDGET=4
STAMP_ASCII=' !"#$%&'\''()*+,-./0123456789:;<=>?@ABCDEFGHIJKLMNOPQRSTUVWXYZ[\]^_`abcdefghijklmnopqrstuvwxyz{|}~'

# Sets STAMP_U to $1 with its quotes and backslashes removed. It splits on them, because ${v//[...]/} takes quadratic time under bash 3.2.
stamp_unq() {
  case $1 in *[\'\"\\]*) ;; *) STAMP_U=$1; return 0 ;; esac
  local IFS=$'\'"\\' f=""; local -a p
  case $- in *f*) f=1 ;; esac
  set -f; p=($1); [ -n "$f" ] || set +f
  IFS=; STAMP_U="${p[*]-}"
}

# Sets STAMP_P to the fields of $2 split at each character of $1, empty fields kept when $1 holds no blank.
stamp_split() {
  local IFS=$1 f=""
  case $- in *f*) f=1 ;; esac
  set -f; STAMP_P=($2); [ -n "$f" ] || set +f
}

# Sets STAMP_J to $1 with each backslash-newline pair removed, as the shell's reader removes it. A read loop, because ${v//...}
# takes quadratic time under bash 3.2.
stamp_join() {
  local line out=""
  STAMP_J=$1
  case $1 in *\\$'\n'*) ;; *) return 0 ;; esac
  while IFS= read -r line; do
    case $line in *\\) out+=${line%\\} ;; *) out+=$line$'\n' ;; esac
  done <<<"$1"
  STAMP_J=${out%$'\n'}
}

# stamp_xs sets STAMP_U to as many x characters as $1 has bytes, and stamp_blanks sets it to as many blanks.
STAMP_XS=x STAMP_BS=' '
stamp_xs() {
  while [ "${#STAMP_XS}" -lt "${#1}" ]; do STAMP_XS+=$STAMP_XS; done
  STAMP_U=${STAMP_XS:0:${#1}}
}
stamp_blanks() {
  while [ "${#STAMP_BS}" -lt "${#1}" ]; do STAMP_BS+=$STAMP_BS; done
  STAMP_U=${STAMP_BS:0:${#1}}
}

# Records rule $1 (0 for a through 9 for j) with outcome $2, keeping the first outcome per rule.
stamp_flag() { [ -n "${STAMP_R[$1]-}" ] || STAMP_R[$1]=$2; }

# Sets STAMP_DEC to the decoded body $1 of a $'...' string, with every character that is no printable ASCII read as ~. Fails on an escape outside the set bash decodes.
stamp_ansi() {
  local r=$1 c h
  STAMP_DEC=""
  while [[ $r =~ $STAMP_ESC_RE ]]; do
    STAMP_DEC+=${BASH_REMATCH[1]}; c=${BASH_REMATCH[2]}; r=${BASH_REMATCH[3]}
    case $c in
      x) [[ $r =~ ^([0-9A-Fa-f]{1,2})(.*)$ ]] || return 1; h=$((16#${BASH_REMATCH[1]})); r=${BASH_REMATCH[2]} ;;
      u) [[ $r =~ ^([0-9A-Fa-f]{1,4})(.*)$ ]] || return 1; h=$((16#${BASH_REMATCH[1]})); r=${BASH_REMATCH[2]} ;;
      U) [[ $r =~ ^([0-9A-Fa-f]{1,8})(.*)$ ]] || return 1; h=$((16#${BASH_REMATCH[1]})); r=${BASH_REMATCH[2]} ;;
      [0-7]) [[ $c$r =~ ^([0-7]{1,3})(.*)$ ]]; h=$((8#${BASH_REMATCH[1]})); r=${BASH_REMATCH[2]} ;;
      c) [ -n "$r" ] || return 1; r=${r:1}; h=0 ;;
      [abeEfnrtv]) h=0 ;;
      \\ | \' | \" | \?) STAMP_DEC+=$c; continue ;;
      *) return 1 ;;
    esac
    if [ "$h" -ge 32 ] && [ "$h" -lt 127 ]; then STAMP_DEC+=${STAMP_ASCII:h-32:1}; else STAMP_DEC+='~'; fi
  done
  STAMP_DEC+=$r
}

# Rules c, d and e on the raw word $1 in a setter's name position.
stamp_name() {
  local w=$1 rest=$1 np="" nm u
  [ -n "$w" ] || return 0
  while [ -n "$rest" ]; do
    case $rest in
      "\$'"*)
        rest=${rest:2}
        if [[ $rest =~ $STAMP_AQ_RE ]]; then
          rest=${BASH_REMATCH[3]}
          stamp_ansi "${BASH_REMATCH[1]}" || { stamp_flag 3 2; return 0; }
          np+=$STAMP_DEC
        else np+=$rest; rest=""; fi ;;
      \'*) rest=${rest:1}; if [[ $rest =~ $STAMP_SQ_RE ]]; then np+=${BASH_REMATCH[1]}; rest=${BASH_REMATCH[2]}; else np+=$rest; rest=""; fi ;;
      \"*) rest=${rest:1}; if [[ $rest =~ $STAMP_DQ_RE ]]; then np+=${BASH_REMATCH[1]//\\/}; rest=${BASH_REMATCH[3]}; else np+=$rest; rest=""; fi ;;
      \\?*) np+=${rest:1:1}; rest=${rest:2} ;;
      =* | +=* | \[*) break ;;
      *) np+=${rest:0:1}; rest=${rest:1} ;;
    esac
  done
  nm=${np%%[=[]*}; nm=${nm%+}
  if [[ $nm == *[\$\`{]* ]]; then
    [ -n "$STAMP_NAMES" ] && stamp_flag 3 2
  elif [ "$nm" = "$STAMP" ]; then
    stamp_flag 2 1
  else
    stamp_unq "$w"; u=$STAMP_U
    [[ ${u#*"$nm"} == *"$STAMP"* ]] && stamp_flag 4 2
  fi
}

# True when the unquoted word $1 is a redirection, with STAMP_SKIP set to the words it takes.
stamp_redir() {
  [[ $1 =~ $STAMP_REDIR_RE ]] || return 1
  STAMP_SKIP=1; [[ $1 =~ $STAMP_REDIR_OP_RE ]] && STAMP_SKIP=2
  return 0
}

# Rules c, d and j for setter $1 with the raw arguments after it.
stamp_setter() {
  local cw=$1 k=0 n o; shift
  local -a A=("$@")
  n=${#A[@]}
  case $cw in
    for | select) [ "$n" -gt 0 ] && stamp_name "${A[0]}"; return 0 ;;
    getopts) [ "$n" -gt 1 ] && stamp_name "${A[1]}"; return 0 ;;
    let) STAMP_ARITH=1 ;;
  esac
  while [ "$k" -lt "$n" ]; do
    stamp_unq "${A[k]}"; o=$STAMP_U
    if stamp_redir "$o"; then k=$((k + STAMP_SKIP)); continue; fi
    case $cw:$o in
      printf:-v) stamp_name "${A[k + 1]-}"; return 0 ;;
      printf:-v?*) stamp_name "${A[k]#-v}"; return 0 ;;
      printf:*) ;;
      let:*) stamp_name "${A[k]}" ;;
      *:--) ;;
      *:[-+]?*)
        case $cw:$o in declare:*n* | typeset:*n* | local:*n*) [ -n "$STAMP_NAMES" ] && stamp_flag 3 2 ;; esac
        case $cw:$o in declare:*i* | typeset:*i* | local:*i* | export:*i* | readonly:*i*) STAMP_ARITH=1 ;; esac
        case $cw:$o in
          read:-*a) k=$((k + 1)); stamp_name "${A[k]-}" ;;
          read:-*[dnNptui] | mapfile:-*[dnOsuCc] | readarray:-*[dnOsuCc]) k=$((k + 1)) ;;
        esac ;;
      *) stamp_name "${A[k]}" ;;
    esac
    k=$((k + 1))
  done
}

# True when the unquoted word $1 names read-back.py, or is a glob whose last part matches that name, which the shell expands to the script.
stamp_rb() {
  local b=${1##*/}
  [ "$b" = read-back.py ] || { [[ $b == *[\*\?\[]* ]] && [[ read-back.py == $b ]]; }
}

# Sets STAMP_U to the script word that python runs with the raw arguments $@, or to nothing when it runs -c or -m code or stdin.
stamp_py_script() {
  local o
  while [ $# -gt 0 ]; do
    stamp_unq "$1"; o=$STAMP_U; STAMP_U=""
    case $o in --*) ;; - | -*[cm]*) return 0 ;; -W | -X) shift ;; -*) ;; *) STAMP_U=$o; return 0 ;; esac
    shift
  done
  STAMP_U=""
}

# True when command word $1, with the raw arguments after it, runs code given inline or on stdin.
stamp_inline() {
  local cw=$1 k=0 n o letters argopts; shift
  local -a A=("$@")
  n=${#A[@]}
  case $cw in
    eval | source | . | trap | alias | xargs) return 0 ;;
    find)
      while [ "$k" -lt "$n" ]; do
        stamp_unq "${A[k]}"
        case $STAMP_U in -exec | -execdir | -ok | -okdir) return 0 ;; esac
        k=$((k + 1))
      done
      return 1 ;;
    bash | sh | zsh | dash | ksh) letters=cs argopts=' -o +o -O +O ' ;;
    perl) letters=eE argopts=' -I -M -m ' ;;
    ruby) letters=e argopts=' -I -r ' ;;
    node) letters=ep argopts=' -r --require ' ;;
    *) [[ $cw =~ $STAMP_PY_RE ]] || return 1; letters=c argopts=' -W -X ' ;;
  esac
  while [ "$k" -lt "$n" ]; do
    stamp_unq "${A[k]}"; o=$STAMP_U
    if stamp_redir "$o"; then k=$((k + STAMP_SKIP)); continue; fi
    case $o in
      - | --eval | --print) return 0 ;;
      --) [ $((k + 1)) -lt "$n" ] && return 1; return 0 ;;
      -m) [[ $cw =~ $STAMP_PY_RE ]] && return 1 ;;
      --*) ;;
      -* | +*)
        [[ $o == -*[$letters]* ]] && return 0
        [[ $argopts == *" $o "* ]] && k=$((k + 1)) ;;
      *) return 1 ;;
    esac
    k=$((k + 1))
  done
  return 0
}

# Rules b, c, d, e, h and i on one segment, $1 its masked text with each blank read as \037 and $2 its raw text of the same length.
# Sets STAMP_SEG_INLINE. A slice costs the length of the text it is cut from, so raw words come from a short window that moves forward.
stamp_seg() {
  local s=$2 sx o=0 wo=0 w="" i=0 n l u b j k cw="" f
  local -a W=()
  STAMP_SEG_INLINE=
  [[ $1 == *[!$'\037']* ]] || return 0
  stamp_unq "$2"; sx=$STAMP_U
  stamp_split $'\037' "$1"
  for f in ${STAMP_P[@]+"${STAMP_P[@]}"}; do
    l=${#f}
    if [ "$l" -gt 0 ]; then
      [ $((o + l)) -le $((wo + ${#w})) ] || { wo=$o; w=${s:o:l+4096}; }
      W+=("${w:o-wo:l}")
    fi
    o=$((o + l + 1))
  done
  n=${#W[@]}
  [ "$n" -gt 0 ] || return 0
  while [ "$i" -lt "$n" ]; do
    stamp_unq "${W[i]}"
    case $STAMP_U in '{' | '}' | then | do | else | if | elif | while | until | '!' | fi | done | esac) i=$((i + 1)) ;; *) break ;; esac
  done
  # Assignment words, redirections and runners with their options, up to the command word.
  while [ "$i" -lt "$n" ]; do
    stamp_unq "${W[i]}"; u=$STAMP_U
    if stamp_redir "$u"; then i=$((i + STAMP_SKIP)); continue; fi
    if [[ $u =~ $STAMP_WORD_ASSIGN_RE ]]; then
      if [ "${BASH_REMATCH[1]}" = "$STAMP" ]; then stamp_flag 1 1
      elif [[ ${u#"${BASH_REMATCH[1]}"} == *"$STAMP"* ]]; then stamp_flag 4 2; fi
      i=$((i + 1)); continue
    fi
    b=${u##*/}
    case " env$STAMP_WRAPPERS" in *" $b "*) ;; *) break ;; esac
    i=$((i + 1))
    while [ "$i" -lt "$n" ]; do
      stamp_unq "${W[i]}"; u=$STAMP_U
      case $u in --) i=$((i + 1)); break ;; -*) ;; *) break ;; esac
      i=$((i + 1))
      case $b:$u in
        env:-u | env:--unset) stamp_name "${W[i]-}"; i=$((i + 1)) ;;
        env:--unset=*) stamp_name "${u#--unset=}" ;;
        env:-u?*) stamp_name "${u#-u}" ;;
        env:-S* | env:--split-string*) STAMP_SEG_INLINE=1 ;;
        arch:-arch) i=$((i + 1)) ;;
        arch:-e) stamp_unq "${W[i]-}"; [[ $STAMP_U =~ $STAMP_WORD_ASSIGN_RE ]] && [ "${BASH_REMATCH[1]}" = "$STAMP" ] && stamp_flag 1 1; i=$((i + 1)) ;;
        arch:-d) stamp_name "${W[i]-}"; i=$((i + 1)) ;;
        env:-C | env:-P | nice:-n | timeout:-s | timeout:-k | stdbuf:-[ioe] | exec:-a | sudo:-[ugCDhprtUT]) i=$((i + 1)) ;;
      esac
    done
    [ "$b" = timeout ] && [ "$i" -lt "$n" ] && i=$((i + 1))
  done
  if [ "$i" -lt "$n" ]; then
    stamp_unq "${W[i]}"; u=$STAMP_U
    [[ $u =~ $STAMP_PLAIN_RE ]] || { [[ $sx == *"$STAMP"* ]] && stamp_flag 1 2; [[ $sx == *read-back.py* ]] && STAMP_PLAIN_NEEDED=1; }
    cw=${u##*/}
    case $STAMP_SETTERS in *" $cw "*) stamp_setter "$cw" "${W[@]:i+1}" ;; esac
    stamp_inline "$cw" "${W[@]:i+1}" && STAMP_SEG_INLINE=1
  fi
  if [ -n "$STAMP_SEG_INLINE" ]; then
    STAMP_HAS_INLINE=1
    [[ $sx =~ $STAMP_ASSIGN_RE ]] && stamp_flag 0 1
  fi
  if [[ $sx == *read-back.py* ]] && { [ -n "$STAMP_SEG_INLINE" ] || [ "$cw" = read-back.py ] || [[ $cw =~ $STAMP_PY_RE ]] || [[ $STAMP_INLINE == *" $cw "* ]]; }; then
    STAMP_PLAIN_NEEDED=1
  fi
  # A glob that the shell expands to read-back.py, as the command word or as the script python runs.
  if [ -n "$cw" ] && stamp_rb "$u"; then STAMP_PLAIN_NEEDED=1
  elif [[ $cw =~ $STAMP_PY_RE ]]; then stamp_py_script "${W[@]:i+1}"; [ -n "$STAMP_U" ] && stamp_rb "$STAMP_U" && STAMP_PLAIN_NEEDED=1
  fi
  # Rule i: a command word the check does not know, followed by env, a setter or inline code and then a mention.
  [ -n "$cw" ] || return 0
  [[ $cw =~ $STAMP_PY_RE ]] && return 0
  case " env$STAMP_WRAPPERS$STAMP_SETTERS$STAMP_INLINE" in *" $cw "*) return 0 ;; esac
  # The first such word scans every later word, so the scan stops there. A python word after the command word makes it a runner.
  # TODO(toolkit): a runner that takes read-back.py itself as its argument, such as uv run, passes, and so does a glob over both the folder
  # and the name. The upgrade is a runner list.
  j=$((i + 1))
  while [ "$j" -lt "$n" ]; do
    stamp_unq "${W[j]}"; b=${STAMP_U##*/}
    if [[ $b =~ $STAMP_PY_RE ]]; then
      stamp_py_script "${W[@]:j+1}"
      { [[ $sx == *read-back.py* ]] || { [ -n "$STAMP_U" ] && stamp_rb "$STAMP_U"; }; } && STAMP_PLAIN_NEEDED=1
    fi
    if [[ $b =~ $STAMP_PY_RE ]] || [[ " env$STAMP_SETTERS$STAMP_INLINE" == *" $b "* ]]; then
      k=$((j + 1))
      while [ "$k" -lt "$n" ]; do
        stamp_unq "${W[k]}"
        [[ $STAMP_U == *"$STAMP"* ]] && { stamp_flag 8 2; return 0; }
        k=$((k + 1))
      done
      return 0
    fi
    j=$((j + 1))
  done
}

# Prints $1 with each newline read as ; and each other blank or quote marker \002 as \037, the form stamp_seg splits words on.
stamp_blank() { printf '%s' "$1" | tr $'\n \t\v\f\r\002' $'\073\037\037\037\037\037\037'; }

# Sets STAMP_U to the masked text $1 with each plain case pattern list after ;; ;& or ;;& read as blanks, because a pattern never runs.
# A list that holds $, a redirection, a newline, a single quote, a backslash or the quote marker \002, or that starts with esac, stays as it is.
stamp_case() {
  local f m p=x k=0 out=""
  STAMP_U=$1
  [[ $1 == *';;'* || $1 == *';&'* ]] || return 0
  stamp_split ';' "$1"
  for f in ${STAMP_P[@]+"${STAMP_P[@]}"}; do
    if [ "$k" -gt 0 ] && { [ -z "$p" ] || [ "${f:0:1}" = '&' ]; } && [[ $f =~ $STAMP_CASE_RE ]]; then
      p=${BASH_REMATCH[1]} m=${BASH_REMATCH[2]}
      [[ $m =~ ^[[:space:]]*esac([[:space:]|]|$) ]] || [[ $m == *[\'\\]* ]] || { stamp_blanks "$m"; f=$p$STAMP_U${f:${#p}+${#m}}; }
    fi
    out+=$f';' p=$f k=$((k + 1))
  done
  STAMP_U=${out:0:${#1}}${1:${#out}}
}

# Runs stamp_seg on each segment, $1 masked text and $2 raw text of the same length, split at ; & | ( ) backticks and newlines.
# It splits once and cuts raw segments from a moving window, so its time grows with the length of the text, not its square.
stamp_segments() {
  local o=0 wo=0 w="" l f
  local -a P
  stamp_split ';&|()`' "$(stamp_blank "$1")"
  P=(${STAMP_P[@]+"${STAMP_P[@]}"})
  for f in ${P[@]+"${P[@]}"}; do
    l=${#f}
    [ $((o + l)) -le $((wo + ${#w})) ] || { wo=$o; w=${2:o:l+4096}; }
    stamp_seg "$f" "${w:o-wo:l}"
    o=$((o + l + 1))
  done
}

# Sets STAMP_SPAN to the text inside the double-quoted code span $1, with each line of a here-document body that opens inside it read as blanks,
# unless an unquoted delimiter's body line holds $(, a backtick or ${. A command substitution inside quotes parses its here-documents.
stamp_span() {
  local in=${1:1:${#1}-2} line l out="" rest d="" q="" t="" h
  STAMP_SPAN=$in
  [[ $in == *'<<'* ]] || return 0
  while IFS= read -r line; do
    if [ -n "$d" ]; then
      l=$line; [ -n "$t" ] && l=${l#"${l%%[!$'\t']*}"}
      if [ "$l" = "$d" ]; then d=""; out+=$line
      elif [ -z "$q" ] && [[ $line == *'$('* || $line == *'`'* || $line == *'${'* ]]; then out+=$line
      else stamp_blanks "$line"; out+=$STAMP_U; fi
    else
      out+=$line; rest=$line
      while [[ $rest =~ ^[^\<]*(\<+)(.*)$ ]]; do
        h=${#BASH_REMATCH[1]}; rest=${BASH_REMATCH[2]}
        [ "$h" -eq 2 ] && [[ $rest =~ $STAMP_HD_RE ]] || continue
        t=${BASH_REMATCH[1]}; q=${BASH_REMATCH[2]}${BASH_REMATCH[3]}; d=${BASH_REMATCH[4]}
      done
    fi
    out+=$'\n'
  done <<<"$in"
  STAMP_SPAN=${out:0:${#in}}
}

# Reads $1 as a shell reads it. Sets SS to the text outside here-document bodies, SM to the same text of the same length with each quoted
# character read as x (a double-quoted span that holds $(, a backtick or ${ stays as code, its quotes read as \002), the STAMP_HD_* arrays
# to each here-document, and STAMP_UNBAL when a quote or a here-document is left open. An open double-quoted span builds in dm and joins
# SM when it closes, so SM is never copied again.
stamp_scan() {
  local line rest pre tok span l off raw inq="" qs=0 cur=-1 ls dm=""
  local -a pend=()
  SM="" SS="" STAMP_UNBAL="" STAMP_LONG="" STAMP_HD_N=0
  STAMP_HD_POS=() STAMP_HD_DELIM=() STAMP_HD_QUOTED=() STAMP_HD_TABS=() STAMP_HD_BODY=() STAMP_HD_INL=()
  while IFS= read -r line || [ -n "$line" ]; do
    if [ "$cur" -ge 0 ]; then
      l=$line; [ "${STAMP_HD_TABS[cur]}" = 1 ] && l=${l#"${l%%[!$'\t']*}"}
      if [ "$l" = "${STAMP_HD_DELIM[cur]}" ]; then
        cur=-1
        if [ "${#pend[@]}" -gt 0 ]; then cur=${pend[0]}; pend=("${pend[@]:1}"); fi
      else
        STAMP_HD_BODY[cur]+=$line$'\n'
      fi
      continue
    fi
    [ "${#line}" -le "$STAMP_MAX_LINE" ] && [ $((${#SS} + ${#line})) -le "$STAMP_MAX_CODE" ] || { STAMP_LONG=1; return 0; }
    ls=$((${#SM} + ${#dm}))
    rest=$line
    while [ -n "$rest" ]; do
      case $inq in
        s | a)
          if { [ "$inq" = s ] && [[ $rest =~ $STAMP_SQ_RE ]] && pre=${BASH_REMATCH[1]} && rest=${BASH_REMATCH[2]}; } ||
            { [ "$inq" = a ] && [[ $rest =~ $STAMP_AQ_RE ]] && pre=${BASH_REMATCH[1]} && rest=${BASH_REMATCH[3]}; }; then
            SS+=$pre\'; stamp_xs "$pre"; SM+=$STAMP_U\'; inq=""
          else
            SS+=$rest; stamp_xs "$rest"; SM+=$STAMP_U; rest=""
          fi ;;
        d)
          if [[ $rest =~ $STAMP_DQ_RE ]]; then
            pre=${BASH_REMATCH[1]}; rest=${BASH_REMATCH[3]}
            SS+=$pre\"; stamp_xs "$pre"; dm+=$STAMP_U\"; inq=""
            span=${SS:qs}
            if [[ $span == *'$('* || $span == *'`'* || $span == *'${'* ]]; then stamp_span "$span"; SM+=$'\002'$STAMP_SPAN$'\002'; else SM+=$dm; fi
            dm=""
          else
            SS+=$rest; stamp_xs "$rest"; dm+=$STAMP_U; rest=""
          fi ;;
        *)
          if [[ $rest =~ $STAMP_UQ_RE ]]; then
            pre=${BASH_REMATCH[1]}; tok=${BASH_REMATCH[2]}; rest=${BASH_REMATCH[3]}
            SS+=$pre; SM+=$pre
            case $tok in
              \\) SS+=\\; SM+=\\; if [ -n "$rest" ]; then SS+=${rest:0:1}; SM+=x; rest=${rest:1}; fi ;;
              \') if [ "${SM: -1}" = '$' ]; then inq=a; else inq=s; fi; SS+=\'; SM+=\' ;;
              \") qs=${#SS}; inq=d; SS+=\"; dm=\" ;;
            esac
          else
            SS+=$rest; SM+=$rest; rest=""
          fi ;;
      esac
    done
    # Here-document openers on this line, found outside quotes.
    rest=${SM:ls}; off=$ls
    while [[ $rest =~ ^([^\<]*)(\<+)(.*)$ ]]; do
      off=$((off + ${#BASH_REMATCH[1]})); tok=${BASH_REMATCH[2]}; rest=${BASH_REMATCH[3]}
      raw=${SS:off+2}
      if [ "${#tok}" -eq 2 ] && [[ $raw =~ $STAMP_HD_RE ]]; then
        STAMP_HD_POS[STAMP_HD_N]=$off
        STAMP_HD_TABS[STAMP_HD_N]=${BASH_REMATCH[1]:+1}
        STAMP_HD_QUOTED[STAMP_HD_N]=${BASH_REMATCH[2]}${BASH_REMATCH[3]}
        STAMP_HD_DELIM[STAMP_HD_N]=${BASH_REMATCH[4]}
        STAMP_HD_BODY[STAMP_HD_N]=""
        pend+=("$STAMP_HD_N"); STAMP_HD_N=$((STAMP_HD_N + 1))
      fi
      off=$((off + ${#tok}))
    done
    if [ -z "$inq" ]; then
      SM+=$'\n'
      if [ "${#pend[@]}" -gt 0 ]; then cur=${pend[0]}; pend=("${pend[@]:1}"); fi
    elif [ "$inq" = d ]; then
      dm+=x
    else
      SM+=x
    fi
    SS+=$'\n'
  done <<<"$1"
  SM+=$dm
  { [ -n "$inq" ] || [ "$cur" -ge 0 ] || [ "${#pend[@]}" -gt 0 ]; } && STAMP_UNBAL=1
  return 0
}

stamp_check() {
  local LC_ALL=C
  local cmd h p t s0 o piece body bx code="" inl="" i trim f k
  local -a HP=()
  STAMP_R=() STAMP_HAS_INLINE="" STAMP_PLAIN_NEEDED="" STAMP_ARITH="" STAMP_NAMES=""
  [ "${#1}" -gt "$STAMP_MAX_ALL" ] && return 4
  stamp_join "$1"; cmd=$STAMP_J
  stamp_unq "$cmd"; t=$STAMP_U
  [[ $t == *"$STAMP"* ]] && STAMP_NAMES=1
  stamp_scan "$cmd"
  # A here-document counts as inline code when its own segment, or a later segment of its pipeline, runs inline code.
  [ -n "$STAMP_LONG" ] && return 4
  if [ "$STAMP_HD_N" -gt 0 ]; then
    stamp_split "$STAMP_SEPS" "$(stamp_blank "$SM")"; HP=(${STAMP_P[@]+"${STAMP_P[@]}"})
  fi
  # Each here-document's segment is the field that holds its opener, and its pipeline runs on through each single | after it.
  h=0 f=0 s0=0
  while [ "$h" -lt "$STAMP_HD_N" ]; do
    p=${STAMP_HD_POS[h]}
    while [ $((s0 + ${#HP[f]})) -le "$p" ]; do s0=$((s0 + ${#HP[f]} + 1)); f=$((f + 1)); done
    o=$s0 k=$f
    while :; do
      piece=${HP[k]-}
      stamp_seg "$piece" "${SS:o:${#piece}}"
      [ -n "$STAMP_SEG_INLINE" ] && STAMP_HD_INL[h]=1
      o=$((o + ${#piece})); t=${SM:o:2}
      case $t in '||' | '|') break ;; '|&') o=$((o + 2)) k=$((k + 2)) ;; '|'?) o=$((o + 1)) k=$((k + 1)) ;; *) break ;; esac
    done
    body=${STAMP_HD_BODY[h]}; stamp_unq "$body"; bx=$STAMP_U
    if [ -n "${STAMP_HD_INL[h]-}" ]; then
      inl+=$bx
      [[ $bx =~ $STAMP_ASSIGN_RE ]] && stamp_flag 0 1
      [[ $bx == *read-back.py* ]] && STAMP_PLAIN_NEEDED=1
    elif [ -z "${STAMP_HD_QUOTED[h]}" ] && [[ $body == *'$('* || $body == *'`'* || $body == *'${'* ]]; then
      code+=$bx
    fi
    h=$((h + 1))
  done
  [[ $SM =~ $STAMP_ASSIGN_RE || $code =~ $STAMP_ASSIGN_RE ]] && stamp_flag 0 1
  stamp_case "$SM"; stamp_segments "$STAMP_U" "$SS"
  [ -n "$code" ] && stamp_segments "$code" "$code"
  if [ -n "$STAMP_HAS_INLINE" ]; then
    stamp_unq "$SS"; t=$STAMP_U$inl$code
    [[ $t =~ $STAMP_BARE_RE ]] && stamp_flag 5 2
  fi
  [ -n "$STAMP_UNBAL" ] && [ -n "$STAMP_NAMES" ] && stamp_flag 6 2
  if [ -n "$STAMP_PLAIN_NEEDED" ]; then
    trim=${1#"${1%%[![:space:]]*}"}; trim=${trim%"${trim##*[![:space:]]}"}
    [[ $trim =~ $READBACK_PLAIN ]] || stamp_flag 7 3
  fi
  if [ -n "$STAMP_NAMES" ] && { [ -n "$STAMP_ARITH" ] || [[ $SM =~ $STAMP_ARITH_RE ]] || [[ $code =~ $STAMP_ARITH_RE ]]; }; then
    stamp_flag 9 2
  fi
  i=0
  while [ "$i" -lt 10 ]; do
    [ -n "${STAMP_R[i]-}" ] && return "${STAMP_R[i]}"
    i=$((i + 1))
  done
  return 0
}

# Runs stamp_check "$1" in a subshell that a timer stops after STAMP_BUDGET seconds, and returns its code, or 4 when the timer stopped it.
stamp_check_timed() {
  local pid wd rc
  ( stamp_check "$1" ) &
  pid=$!
  ( sleep "$STAMP_BUDGET"; kill -TERM "$pid" ) >/dev/null 2>&1 &
  wd=$!
  wait "$pid" 2>/dev/null; rc=$?
  kill "$wd" 2>/dev/null
  [ "$rc" -le 4 ] || rc=4
  return "$rc"
}

#!/bin/sh

#
# brio -- sync and build the FreeBSD system from source.
#
. "$(dirname $(readlink -f "${0}"))/../libexec/subr.sh"

MODE_WORLD="world"
MODE_KERN="kernel"
MODE_UNIVERSE="universe"
MODE_SYNC="sync"
MODE_LOG="log"
SRC_DEFAULT="${SRC}"

MAKE="make"
ETCUPDATE="etcupdate"
NEXTBOOT="nextboot"
KLD_FILEMON="filemon"

EXIT_NO_UPDATES=127
EXIT_NO_HISTORY=127
EXIT_WRONG_HIST_ENTRY=3

COMMON_MODES_USAGE_PREFIX="[-C source_dir] [-j jobs]"
WORLD_INSTALL_OPTS_USAGE_STR="[-DE]"
KERN_INSTALL_OPTS_USAGE_STR="[-n kern_install_name] [-x]"
KERN_NAME_USAGE_STR="kernel"
define_usage -m "${MODE_WORLD}" "[-i ${WORLD_INSTALL_OPTS_USAGE_STR}]"
define_usage -m "${MODE_KERN}" "[-i ${KERN_INSTALL_OPTS_USAGE_STR} | -t] ${KERN_NAME_USAGE_STR}"
define_usage -m "${MODE_UNIVERSE}" "[-i ${WORLD_INSTALL_OPTS_USAGE_STR} ${KERN_INSTALL_OPTS_USAGE_STR}] ${KERN_NAME_USAGE_STR}"
define_usage -m "${MODE_SYNC}" "[-r remote] [branch]"
define_usage -m "${MODE_LOG}" -- "$(cat <<__EOF__

-l
[-f] number
__EOF__
)"

do_etcupdate()
{
	do_prog_root "${ETCUPDATE}" ${@}
}
do_nextboot_kern()
{
	local kern="${1}"
	do_prog_root "${NEXTBOOT}" -k "${kern}"
}
do_make()
{
	local o="" root=""
	eval "${BEFORE_OPTS_EVAL}"
	while getopts "r" o; do
		case "${o}" in
		r)	set_flag root ;;
		esac
	done
	eval "${AFTER_OPTS_EVAL}"
	local src="${1}"
	local make_cmd="${2}"
	local make_vars="${3}"
	local wrapper_func="do_prog_root"
	check_flag root || wrapper_func="do_prog"
	"${wrapper_func}" "${MAKE}" -C "${src}" -j "${Jobs}" ${make_cmd} ${make_vars}
}

get_kern_conf_dir()
{
	local src="${1}"
	local arch="${2}"
	echo "${src}/sys/${arch}/conf"
}

SYNC_REMOTE_DEFAULT="origin"
HIST_FILE="${PROG_LOCAL_SHARE}/sync.hist"
HIST_ENTRY_SEP=","
HIST_ENTRY_FILE_VAR_PREFIX="HIST_ENTRY_FIELD_"
set_var "${HIST_ENTRY_FILE_VAR_PREFIX}TS" 1
set_var "${HIST_ENTRY_FILE_VAR_PREFIX}REV_BEFORE" 2
set_var "${HIST_ENTRY_FILE_VAR_PREFIX}REV_AFTER" 3
get_hist_entries()
{
	tail -r "${HIST_FILE}" 2>/dev/null
}
get_hist_entries_count()
{
	lines "$(get_hist_entries)"
}
# Sets Hist_entries_count
ensure_get_hist_entries_count()
{
	local count=$(get_hist_entries_count)
	if [ "${count}" -le 0 ]; then
		warnx "History is empty"
		exit ${EXIT_NO_HISTORY}
	fi
	Hist_entries_count="${count}"
}
sync_format_hist_entry()
{
	local ts="${1}"
	local rev_before="${2}"
	local rev_after="${3}"
	echo "${ts}${HIST_ENTRY_SEP}${rev_before}${HIST_ENTRY_SEP}${rev_after}"
}
sync_add_hist_entry()
{
	local ts="${1}"
	local rev_before="${2}"
	local rev_after="${3}"
	mkfiledir_sure "${HIST_FILE}"
	write_file_sure -a "${HIST_FILE}" $(sync_format_hist_entry "${ts}" \
	    "${rev_before}" "${rev_after}")
}
parse_hist_entry_field()
{
	local entry="${1}"
	local field="${2}"
	echo "${entry}" |cut -d "${HIST_ENTRY_SEP}" -f "${field}"
}
parse_hist_entry()
{
	local entry="${1}"
	local field_suffix="${2}"
	local field_var="${HIST_ENTRY_FILE_VAR_PREFIX}${field_suffix}"
	local field=$(get_var "${field_var}")
	parse_hist_entry_field "${entry}" "${field}"
}
get_hist_entry()
{
	local line="${1}"
	local hist_entries=$(get_hist_entries)
	line "${line}" "${hist_entries}"
}
sync_current_branch_action()
{
	local branch="${1}"
	local sync_remote="${2}"
	git_pull -C "${Src}" -e "${sync_remote}" "${branch}"
}
sync_other_branch_preaction()
{
	local branch="${1}"
	local sync_remote="${2}"
	"${GIT}" -C "${Src}" checkout "${branch}" || err "Cannot checkout branch: ${branch}"
}
sync_other_branch_postaction()
{
	local branch="${1}"
	local sync_remote="${2}"
	"${GIT}" -C "${Src}" checkout - || err "Cannot checkout to previous branch"
	"${GIT}" -C "${Src}" rebase "${branch}" ||
	    err "Cannot rebase $(git_get_branch -C "${Src}") on top of ${branch}"
}
sync_other_branch_action()
{
	local branch="${1}"
	local sync_remote="${2}"
	git_pull -C "${Src}" -e "${sync_remote}" "${branch}"
}
sync_branch()
{
	local o="" preaction_func="" postaction_func=""
	eval "${BEFORE_OPTS_EVAL}"
	while getopts "e:t:" o; do
		case "${o}" in
		e)	preaction_func="${OPTARG}" ;;
		t)	postaction_func="${OPTARG}" ;;
		esac
	done
	eval "${AFTER_OPTS_EVAL}"
	local action_func="${1}"
	local branch="${2}"
	local sync_remote="${3}"
	safe_call_func "${preaction_func}" "${branch}" "${sync_remote}"
	local rev_before=$(git_get_rev -C "${Src}")
	"${action_func}" "${branch}" "${sync_remote}"
	local rev_after=$(git_get_rev -C "${Src}")
	safe_call_func "${postaction_func}" "${branch}" "${sync_remote}"
	if [ "${rev_before}" = "${rev_after}" ]; then
		return "${EXIT_NO_UPDATES}"
	else
		sync_add_hist_entry $(now) "${rev_before}" "${rev_after}"
		return "${EXIT_SUCC}"
	fi
}
OPTS_SYNC="r:"
handle_opts_sync()
{
	case "${o}" in
	r)	Sync_remote="${OPTARG}" ;;
	?)	usage ;;
	esac
}
handle_mode_sync()
{
	local sync_remote="${Sync_remote:-"${SYNC_REMOTE_DEFAULT}"}"
	ensure_prog "${GIT}"
	local current_br=$(git_get_branch -C "${Src}")
	local br="${1:-"${current_br}"}"
	git_ensure_has_branch -C "${Src}" -r "${sync_remote}" "${br}"
	git_ensure_clean -C "${Src}"
	if [ "${current_br}" = "${br}" ]; then
		sync_branch sync_current_branch_action "${br}" "${sync_remote}"
	else
		sync_branch -e sync_other_branch_preaction \
		    -t sync_other_branch_postaction sync_other_branch_action \
		    "${br}" "${sync_remote}"
		local ret="${?}"
		if [ "${ret}" -eq "${EXIT_NO_UPDATES}" ]; then
			info "No updates available"
		fi
		return "${ret}"
	fi

}

LOG_QUIT_CMD="q"
LOG_LIST_CMD="l"
LOG_LONG_SUFFFIX="f"
log_list_hist_entries()
{
	local entries=$(get_hist_entries)
	local entry=""
	local num=1
	for entry in ${entries}; do
		local ts=$(parse_hist_entry "${entry}" "TS")
		local date=$(date2 "${ts}" "%s" "%c")
		local rev_before=$(parse_hist_entry "${entry}" "REV_BEFORE")
		local rev_after=$(parse_hist_entry "${entry}" "REV_AFTER")
		local rev_before_short=$("${GIT}" -C "${Src}" rev-parse \
		    --short "${rev_before}")
		local rev_after_short=$("${GIT}" -C "${Src}" rev-parse \
		    --short "${rev_after}")
		local commits_count=$("${GIT}" -C "${Src}" rev-list --count \
		    "${rev_before}..${rev_after}")
		echo "${num}) ${date} ${rev_before_short}..${rev_after_short} \
(${commits_count} commits)"
		num=$((num + 1))
	done
}
log_log_entry_commits()
{
	local o="" full_log="" use_warnx=""
	eval "${BEFORE_OPTS_EVAL}"
	while getopts "fx" o; do
		case "${o}" in
		f)	set_flag full_log ;;
		x)	set_flag use_warnx ;;
		esac
	done
	eval "${AFTER_OPTS_EVAL}"
	local num="${1}"
	local entry=$(get_hist_entry "${num}")
	ensure_get_hist_entries_count
	local hist_entries_count="${Hist_entries_count}"
	if [ "${num}" -lt 1 ] || [ "${num}" -gt "${hist_entries_count}" ]; then
		local warn_func="warn"
		! check_flag use_warnx || warn_func="warnx"
		"${warn_func}" "Wrong number.  Use $(log_get_commits_range_str "${hist_entries_count}")"
		return ${EXIT_WRONG_HIST_ENTRY}
	fi
	local rev_start=$(parse_hist_entry "${entry}" "REV_BEFORE")
	local rev_end=$(parse_hist_entry "${entry}" "REV_AFTER")
	local git_log_opts="--reverse"
	check_flag full_log || appendto git_log_opts "--oneline"
	"${GIT}" -C "${Src}" log ${git_log_opts} "${rev_start}..${rev_end}"
}
log_get_commits_range_str()
{
	local hist_entries_count="${1}"
	local range_suffix="-${hist_entries_count}"
	test "${hist_entries_count}" -ne 1 || range_suffix=""
	echo "1${range_suffix}"
}
log_get_interactive_prompt_options()
{
	local hist_entries_count="${1}"
	local range_suffix="-${hist_entries_count}"
	test "${hist_entries_count}" -ne 1 || range_suffix=""
	echo "[$(log_get_commits_range_str "${hist_entries_count}")[${LOG_LONG_SUFFFIX}]/${LOG_QUIT_CMD}]"
}
log_list_hist_entries_interactive()
{
	log_list_hist_entries
	ensure_get_hist_entries_count
	local hist_entries_count="${Hist_entries_count}"
	local input=""
	local input_valid=""
	while true; do
		clear_flag input_valid
		read_input -p "Select $(log_get_interactive_prompt_options "${hist_entries_count}")" input
		case "${input}" in
		"${LOG_LIST_CMD}")
			set_flag input_valid
			log_list_hist_entries
			;;
		"${LOG_QUIT_CMD}")	break ;;
		[0-9]*)
			local last_char=$(char -1 "${input}")
			local num=""
			local log_opts=""
			if [ "${last_char}" != "${LOG_LONG_SUFFFIX}" ]; then
				num="${input}"
			else
				appendto log_opts "-f"
				num=$(echo "${input}" |sed "s/.$//")
			fi
			if check_number "${num}"; then
				set_flag input_valid
				log_log_entry_commits -x ${log_opts} "${num}"
			else
				clear_flag input_valid
			fi
			;;
		*)	clear_flag input_valid ;;
		esac
		if ! check_flag input_valid; then
			warnx "Wrong input.  Use $(log_get_interactive_prompt_options "${hist_entries_count}")"
			continue
		fi
	done
}
OPTS_LOG="fl"
handle_opts_log()
{
	case "${1}" in
	f)	set_flag Full_log ;;
	l)	set_flag Log_list ;;
	?)	usage ;;
	esac
}
handle_mode_log()
{
	if check_flag Log_list; then
		test "${#}" -eq 0 || usage
		log_list_hist_entries
	elif test "${#}" -ne 0; then
		local num="${1}"
		local log_opts=""
		! check_flag Full_log || appendto log_opts "-f"
		log_log_entry_commits ${log_opts} "${num}"
		test "${?}" -eq 0 || exit ${EXIT_WRONG_HIST_ENTRY}
	else
		log_list_hist_entries_interactive
	fi
}

BUILD_MODE_OPT_INSTALL="i"
MAKE_TARGET_BUILD_PREFIX="build"
MAKE_TARGET_INSTALL_PREFIX="install"
has_universe_submode()
{
	local submode="${1}"
	check_mode "${submode}" || check_mode "${MODE_UNIVERSE}"
}
has_world()
{
	has_universe_submode "${MODE_WORLD}"
}
has_kern()
{
	has_universe_submode "${MODE_KERN}"
}
build_modes_handle_opts()
{
	case "${1}" in
	i)	set_flag Install ;;
	D)	set_flag No_delete_old ;;
	E)	set_flag No_etcupdate ;;
	n)	Kern_inst_name="${OPTARG}" ;;
	t)	set_flag Kern_test ;;
	x)	set_flag Kern_nextboot ;;
	?)	usage ;;
	esac
}
build_modes_validate_opts()
{
	local o="" kern=""
	eval "${BEFORE_OPTS_EVAL}"
	while getopts "k:" o; do
		case "${o}" in
		k)	kern="${OPTARG}" ;;
		esac
	done
	eval "${AFTER_OPTS_EVAL}"
	if check_flag Install; then
		# -i and -t are mutually exclusive
		has_kern && check_flag Kern_test && usage
	else
		has_world && (check_flag No_delete_old ||
		    check_flag No_etcupdate) && usage
		has_kern && (test -n "${Kern_inst_name}" ||
	 	    check_flag Kern_nextboot) && usage
	fi
	if check_flag Kern_test; then
		set_flag Install
		set_flag Kern_nextboot
		Kern_inst_name="${kern}${KERN_INST_KERN_NAME_SUFFIX_TEST}"
	fi
	local ensure_progs=""
	# etcupdate(8) is used only during install
	check_flag No_etcupdate || ! check_flag Install || appendto ensure_progs "${ETCUPDATE}"
	# nextboot(8) is used only during install
	! check_flag Kern_nextboot || ! check_flag Install || appendto ensure_progs "${NEXTBOOT}"
	test -z "${ensure_progs}" || ensure_prog "${ensure_progs}"
}
build_modes_validate()
{
	ensure_prog "${MAKE}"
	build_modes_validate_opts ${@}
}
build_modes_preinstall()
{
	! has_world || world_preinstall
}
build_modes_postinstall()
{
	! has_world || world_postinstall
	! has_kern || kern_postinstall
}
build_modes_premake()
{
	ensure_kld "${KLD_FILEMON}"
	if check_flag Install; then
		build_modes_preinstall
	fi
}
build_modes_postmake()
{
	if check_flag Install; then
		build_modes_postinstall
	fi
}
build_modes_make()
{
	local make_args="${@}"
	local do_make_opts=""
	! check_flag Install || appendto do_make_opts "-r"
	do_make ${do_make_opts} "${Src}" "${make_args}"
}
build_modes_action()
{
	local o="" kern=""
	eval "${BEFORE_OPTS_EVAL}"
	while getopts "k:" o; do
		case "${o}" in
		k)	kern="${OPTARG}" ;;
		esac
	done
	eval "${AFTER_OPTS_EVAL}"
	build_modes_premake
	local make_cmd=""
	local make_vars=""
	if has_world; then
		world_make_cmd_args
		appendto make_cmd "${Make_cmd}"
		appendto make_vars "${Make_vars}"
	fi
	if has_kern; then
		kern_make_cmd_args "${kern}"
		appendto make_cmd "${Make_cmd}"
		appendto make_vars "${Make_vars}"
	fi
	local make_args="${make_cmd} ${make_vars}"
	build_modes_make "${make_args}"
	build_modes_postmake
}

WORLD_MAKE_TARGET="world"
WORLD_DELETE_OLD_MAKE_CMD="delete-old delete-old-libs -DBATCH_DELETE_OLD_FILES"
world_preinstall()
{
	if ! check_flag No_etcupdate; then
		do_etcupdate -p
	fi
}
# Sets Make_{cmd,vars}
world_make_cmd_args()
{
	local cmd="${WORLD_MAKE_TARGET}"
	local vars=""
	if check_flag Install; then
		prefix cmd "${MAKE_TARGET_INSTALL_PREFIX}"
		check_flag No_delete_old || appendto vars "${WORLD_DELETE_OLD_MAKE_CMD}"
	else
		prefix cmd "${MAKE_TARGET_BUILD_PREFIX}"
	fi
	Make_cmd="${cmd}"
	Make_vars="${vars}"
}
world_postinstall()
{
	if ! check_flag No_etcupdate; then
		do_etcupdate -B
	fi
}
OPTS_WORLD="${BUILD_MODE_OPT_INSTALL}DE"
handle_opts_world()
{
	build_modes_handle_opts "${1}"
}
handle_mode_world()
{
	build_modes_validate
	test "${#}" -eq 0 || usage
	build_modes_action
}

KERN_MAKE_TARGET="kernel"
KERN_MAKE_INSTALL_VAR="INSTKERNNAME"
KERN_MAKE_KERN_CONF_VAR="KERNCONF"
KERN_INST_KERN_NAME_DEFAULT="kernel"
KERN_INST_KERN_NAME_PREFIX="${KERN_INST_KERN_NAME_DEFAULT}."
KERN_INST_KERN_NAME_SUFFIX_TEST=".test"
kern_ensure_kern_conf()
{
	local kern="${1}"
	ensure_file "${Kern_conf_dir}/${kern}"
}
kern_get_full_inst_kern_name()
{
	local kern=""
	if [ -z "${Kern_inst_name}" ]; then
		kern="${KERN_INST_KERN_NAME_DEFAULT}"
	else
		kern="${KERN_INST_KERN_NAME_PREFIX}${Kern_inst_name}"
	fi
	echo "${kern}"
}
# Sets Make_{cmd,vars}
kern_make_cmd_args()
{
	local kern="${1}"
	local full_inst_kern_name=$(kern_get_full_inst_kern_name)
	local cmd=""
	local vars="${KERN_MAKE_KERN_CONF_VAR}=${kern}"
	if ! check_flag Install || check_flag Kern_test; then
		appendto cmd "${MAKE_TARGET_BUILD_PREFIX}${KERN_MAKE_TARGET}"
	fi
	if check_flag Install; then
		appendto cmd "${MAKE_TARGET_INSTALL_PREFIX}${KERN_MAKE_TARGET}"
	fi
	test -z "${Kern_inst_name}" || appendto vars "${KERN_MAKE_INSTALL_VAR}=${full_inst_kern_name}"
	Make_cmd="${cmd}"
	Make_vars="${vars}"
}
kern_postinstall()
{
	if check_flag Kern_nextboot; then
		local kern=$(kern_get_full_inst_kern_name)
		do_nextboot_kern "${kern}"
	fi
}
OPTS_KERNEL="${BUILD_MODE_OPT_INSTALL}n:tx"
handle_opts_kernel()
{
	build_modes_handle_opts "${1}"
}
handle_mode_kernel()
{
	test "${#}" -eq 1 || usage
	local kern="${1}"
	build_modes_validate -k "${kern}"
	kern_ensure_kern_conf "${kern}"
	build_modes_action -k "${kern}"
}

OPTS_UNIVERSE="${OPTS_WORLD}${OPTS_KERN}"
handle_opts_universe()
{
	build_modes_handle_opts "${1}"
}
handle_mode_universe()
{
	test "${#}" -eq 1 || usage
	local kern="${1}"
	build_modes_validate -k "${kern}"
	build_modes_action -k "${kern}"
}

OPTS="C:j:"
handle_opts()
{
	case "${1}" in
	C)	Src="${OPTARG}" ;;
	j)	Jobs="${OPTARG}" ;;
	?)	usage ;;
	esac
}

MAX_JOBS=$(sysctl -n "hw.ncpu")
JOBS_DEFAULT="${MAX_JOBS}"
ensure_os "${OS_FREEBSD}"
eval "${HANDLE_OPTS_EVAL}"
: ${Src:="${SRC_DEFAULT}"}
: ${Jobs:="${JOBS_DEFAULT}"}
ensure_dir "${Src}"
Arch=$(get_arch)
Kern_conf_dir=$(get_kern_conf_dir "${Src}" "${Arch}")
test "${#}" -ne 0 || usage
handle_mode_abbrev ${@}

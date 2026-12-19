#!/bin/sh

#
# git.sh -- git(1) subroutines.
#

__GIT_SH__=1
test -n "${__SUBR_SH__}" || . "subr.sh"

GIT="git"
GIT_DIR=".git"
GIT_FETCH_HEAD="FETCH_HEAD"

git_get_git_dir()
{
	_GIT_GET_GIT_DIR_USAGE="path"
	local path="${1}"
	test "${#}" -eq 1 || _subr_usage git_get_git_dir
	echo "${path}/${GIT_DIR}"

}

git_check_init()
{
	_GIT_CHECK_INIT_USAGE="[-C path]"
	local o="" path=""
	eval "${BEFORE_OPTS_EVAL}"
	while getopts  "C:" o; do
		case "${o}" in
		C)	path="${OPTARG}" ;;
		?)	_subr_usage git_check_init ;;
		esac
	done
	eval "${AFTER_OPTS_EVAL}"
	test "${#}" -eq 0 || _subr_usage git_get_branch
	: ${path:="."}
	check_dir "${path}" $(git_get_git_dir "${path}") && return
	mkdir_sure "${path}"
	"${GIT}" -C "${path}" init
}

git_get_branch()
{
	_GIT_GET_BRANCH_USAGE="[-C path]"
	local o="" path=""
	eval "${BEFORE_OPTS_EVAL}"
	while getopts  "C:" o; do
		case "${o}" in
		C)	path="${OPTARG}" ;;
		?)	_subr_usage git_get_branch ;;
		esac
	done
	eval "${AFTER_OPTS_EVAL}"
	test "${#}" -eq 0 || _subr_usage git_get_branch
	: ${path:="."}
	"${GIT}" -C "${path}" branch --show-current
}

git_get_all_branches()
{
	_GIT_GET_ALL_BRANCHES_USAGE="[-C path]"
	local o="" path=""
	eval "${BEFORE_OPTS_EVAL}"
	while getopts  "C:" o; do
		case "${o}" in
		C)	path="${OPTARG}" ;;
		?)	_subr_usage git_get_all_branch ;;
		esac
	done
	eval "${AFTER_OPTS_EVAL}"
	test "${#}" -eq 0 || _subr_usage git_get_all_branches
	: ${path:="."}
	"${GIT}" -C "${path}" branch |sed "s/^[\* ]*//"

}

git_ensure_has_branch()
{
	_GIT_ENSURE_HAS_BRANCH_USAGE="[-C path] [-r remote] branch"
	local o="" path="" remote=""
	eval "${BEFORE_OPTS_EVAL}"
	while getopts  "C:r:" o; do
		case "${o}" in
		C)	path="${OPTARG}" ;;
		r)	remote="${OPTARG}" ;;
		?)	_subr_usage git_ensure_has_branch ;;
		esac
	done
	eval "${AFTER_OPTS_EVAL}"
	test "${#}" -eq 1 || _subr_usage git_ensure_has_branch
	: ${path:="."}
	local br="${1}"
	if ! match -q "${br}" "$(git_get_all_branches -C "${path}")"; then
		local is_err=1
		if [ -n "${remote}" ]; then
			git_fetch_create_branch -C "${path}" "${remote}" "${br}"
			is_err="${?}"
		fi
		test "${is_err}" -eq 0 || err "${GIT} branch doesn't exist: ${br}"
	fi
}

git_get_rev()
{
	_GIT_GET_REV_USAGE="[-C path]"
	local o="" path=""
	eval "${BEFORE_OPTS_EVAL}"
	while getopts  "C:" o; do
		case "${o}" in
		C)	path="${OPTARG}" ;;
		?)	_subr_usage git_get_rev ;;
		esac
	done
	eval "${AFTER_OPTS_EVAL}"
	test "${#}" -eq 0 || _subr_usage git_get_rev
	: ${path:="."}
	"${GIT}" -C "${path}" rev-parse HEAD
}

git_check_clean()
{
	_GIT_CHECK_CLEAN_USAGE="[-C path]"
	local o="" path=""
	eval "${BEFORE_OPTS_EVAL}"
	while getopts  "C:" o; do
		case "${o}" in
		C)	path="${OPTARG}" ;;
		?)	_subr_usage git_check_clean ;;
		esac
	done
	eval "${AFTER_OPTS_EVAL}"
	test "${#}" -eq 0 || _subr_usage git_check_clean
	: ${path:="."}
	local status=$("${GIT}" -C "${path}" status --porcelain)
	test -z "${status}"
}

git_ensure_clean()
{
	_GIT_ENSURE_CLEAN_USAGE="[-C path]"
	local o="" path=""
	eval "${BEFORE_OPTS_EVAL}"
	while getopts  "C:" o; do
		case "${o}" in
		C)	path="${OPTARG}" ;;
		?)	_subr_usage git_ensure_clean ;;
		esac
	done
	eval "${AFTER_OPTS_EVAL}"
	test "${#}" -eq 0 || _subr_usage git_ensure_clean
	: ${path:="."}
	git_check_clean -C "${path}" || err "${GIT} working tree is dirty"
}

git_pull()
{
	_GIT_PULL_USAGE="[-C path] [-e] remote branch"
	local o="" path="" need_error=""
	eval "${BEFORE_OPTS_EVAL}"
	while getopts  "C:e" o; do
		case "${o}" in
		C)	path="${OPTARG}" ;;
		e)	set_flag need_error ;;
		?)	_subr_usage git_pull ;;
		esac
	done
	eval "${AFTER_OPTS_EVAL}"
	test "${#}" -eq 2 || _subr_usage git_pull
	: ${path:="."}
	local remote="${1}"
	local br="${2}"
	"${GIT}" -C "${path}" pull "${remote}" "${br}"
	local pull_res="${?}"
	if check_flag "${need_error}"; then
		test "${pull_res}" -eq 0 ||
			err "Cannot pull branch ${br} from remote: ${remote}"
	fi
	return "${pull_res}"
}

git_fetch_create_branch()
{
	_GIT_FETCH_CREATE_BRANCH_USAGE="[-C path] [-e] remote branch"
	local o="" path="" need_error=""
	eval "${BEFORE_OPTS_EVAL}"
	while getopts  "C:e" o; do
		case "${o}" in
		C)	path="${OPTARG}" ;;
		e)	set_flag need_error ;;
		?)	_subr_usage git_pull ;;
		esac
	done
	eval "${AFTER_OPTS_EVAL}"
	test "${#}" -eq 2 || _subr_usage git_pull
	: ${path:="."}
	local remote="${1}"
	local br="${2}"
	"${GIT}" -C "${path}" fetch "${remote}" "${br}"
	local fetch_res="${?}"
	if [ "${fetch_res}" -eq 0 ]; then
		! check_flag "${need_error}" ||
		    err "Cannot fetch branch ${br} from remote ${remote}"
		return "${fetch_res}"
	fi
	"${GIT}" checkout -b "${br}" "${GIT_FETCH_HEAD}"
	local checkout_res="${?}"
	if check_flag "${need_error}"; then
		test "${checkout_res}" -eq 0 || err "Cannot checkout branch ${br}"
	fi
	return "${checkout_res}"
}

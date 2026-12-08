#!/usr/bin/env bash
# shellcheck disable=SC1083,SC2054,SC2121,SC2207
#--------------------------------------------------------------------------------------------------
# Github: https://github.com/007revad/Synology_HDD_db
# Script verified at https://www.shellcheck.net/
#
# To run in task manager as root (manually or scheduled):
# /volume1/scripts/syno_hdd_db.sh  # replace /volume1/scripts/ with path to script
#
# To run in a shell (replace /volume1/scripts/ with path to script):
# sudo -i /volume1/scripts/syno_hdd_db.sh
#  or
# sudo -i /volume1/scripts/syno_hdd_db.sh -showedits
#  or
# sudo -i /volume1/scripts/syno_hdd_db.sh -force -showedits
#--------------------------------------------------------------------------------------------------
# https://smarthdd.com/database/

# RECENT CHANGES
# Make DSM read md0 and md1 from SSD drive(s) if internal SSD and HDD are installed.
# https://github.com/007revad/Synology_HDD_db/issues/318
# https://www.techspark.de/speed-up-synology-dsm-with-hdd-ssd/
# https://raid.wiki.kernel.org/index.php/Write-mostly

# TODO
# Enable SMART Attributes button on Storage Manager
# disabled:e.healthInfoDisabled
# enabled:e.healthInfoDisabled
# /var/packages/StorageManager/target/ui/storage_panel.js


scriptver="v3.7.142"
script=Synology_HDD_db
repo="007revad/Synology_HDD_db"
scriptname=syno_hdd_db

# Check BASH variable is bash
if [ ! "$(basename "$BASH")" = bash ]; then
    echo "This is a bash script. Do not run it with $(basename "$BASH")"
    printf \\a
    exit 1
fi

# Check script is running on a Synology NAS
if ! /usr/bin/uname -a | grep -q -i synology; then
    echo "This script is NOT running on a Synology NAS!"
    echo "Copy the script to a folder on the Synology"
    echo "and run it from there."
    exit 1
fi

ding(){ 
    [[ -t 1 ]] && printf \\a
}

usage(){ 
    cat <<EOF
$script $scriptver - by 007revad

Usage: $(basename "$0") [options]

Options:
  -s, --showedits       Show edits made to <model>_host db and db.new file(s)
  -n, --noupdate        Prevent DSM updating the compatible drive databases
  -r, --ram             Disable memory compatibility checking (DSM 7.x only)
                        and sets max memory to the amount of installed memory
  -f, --force           Force DSM to not check drive compatibility
                        Do not use this option unless absolutely needed
  -i, --incompatible    Change incompatible drives to supported
                        Do not use this option unless absolutely needed
  -w, --wdda            Disable WD Device Analytics to prevent DSM showing
                        a false warning for WD drives that are 3 years old
                          DSM 7.2.1 and later already has WDDA disabled
  -p, --pcie            Enable creating volumes on M2 in unknown PCIe adaptor
  -e, --email           Disable colored text in output scheduler emails
  -S, --ssd=DRIVE       Enable write_mostly on internal HDDs so DSM primarily 
                        reads from internal SSDs or your specified drives
                          -S automatically sets internal SSDs as DSM preferred
                          --ssd=DRIVE requires the fast drive(s) as argument,
                          or restore as the argument to reset drives to default
                          --ssd=sata1 or --ssd=sata1,sata2 or --ssd=sda etc
                          --ssd=restore
      --restore         Undo all changes made by the script (except -S --ssd)
                        To restore all changes including write_mostly use
                          --restore --ssd=restore
      --autoupdate=AGE  Auto update script (useful when script is scheduled)
                          AGE is how many days old a release must be before
                          auto-updating. AGE must be a number: 0 or greater
  -I, --ihm             Update IronWolf Health Management to 2.5.1 to support
                        recent model IronWolf and IronWolf Pro drives.
                        For NAS with x86_64 CPUs only
                        Installs IHM on '22 series and newer models (untested)
      --reboot          Reboot after a DSM update when build number has changed
                        Only works if script is running from a boot-up schedule
                        Only needed if NVMe volume or PCIe card need a 2nd
                        reboot after DSM update
                        --reboot is ignored unless running by a Boot-up task
  -h, --help            Show this help message
  -v, --version         Show the script version

EOF
    exit 0
}


scriptversion(){ 
    cat <<EOF
$script $scriptver - by 007revad

See https://github.com/$repo
EOF
    exit 0
}


# Save options used
args=("$@")

# Check for flags with getopt
if options="$(getopt -o SIabcdefghijklmnopqrstuvwxyz0123456789 -l \
    ssd:,ihm,restore,showedits,noupdate,nodbupdate,m2,force,incompatible,ram,pcie,wdda,email,autoupdate:,reboot,help,version,debug -- "$@")"; then
    eval set -- "$options"
    while true; do
        case "$1" in
            -d|--debug)         # Show and log debug info
                debug=yes
                ;;
            -e|--email)         # Disable colour text in task scheduler emails
                color=no
                ;;
            --restore)          # Restore changes from backups
                restore=yes
                if echo "${args[@]}" | grep -q -- '--ssd=restore'; then
                    ssd_restore=yes
                fi
                #break
                ;;
            -s|--showedits)     # Show edits done to host db file
                showedits=yes
                ;;
            -S)                 # Enable writemostly for md0 and md1
                ssd=yes
                ;;
            --ssd)              # Enable writemostly for md0 and md1
                ssd=yes
                if [[ ${2,,} == "restore" ]]; then
                    ssd_restore=yes
                else
                    IFS=$','
                    for d in $2; do ssds_writemostly+=("${d,,}"); done
                    unset IFS
                fi
                shift
                ;;
            -n|--nodbupdate|--noupdate)  # Disable disk compatibility db updates
                nodbupdate=yes
                ;;
            -m|--m2)            # Don't add M.2 drives to db files
                m2=no
                ;;
            -f|--force)         # Disable "support_disk_compatibility"
                force=yes
                ;;
            -i|--incompatible)  # Change incompatible drives to supported
                incompatible=yes
                ;;
            -r|--ram)           # Disable "support_memory_compatibility"
                ram=yes
                ;;
            -w|--wdda)          # Disable "support_wdda"
                wdda=no
                ;;
            -p|--pcie)          # Enable creating volumes on M2 in unknown PCIe adaptor
                forcepci=yes
                ;;
            -I|--ihm)           # Update IronWolf Health Management
                ihm=yes
                ;;
            --autoupdate)       # Auto update script
                autoupdate=yes
                if [[ $2 =~ ^[0-9]+$ ]]; then
                    delay="$2"
                    shift
                else
                    delay="0"
                fi
                ;;
            --reboot)           # Reboot once more after major DSM update
                do_reboot="yes"
                ;;
            -h|--help)          # Show usage options
                usage
                ;;
            -v|--version)       # Show script version
                scriptversion
                ;;
            --)
                shift
                break
                ;;
            *)                  # Show usage options
                echo -e "Invalid option '$1'\n"
                usage "$1"
                ;;
        esac
        shift
    done
else
    echo
    usage
fi


# shellcheck disable=SC2317  # Don't warn about unreachable commands in this function
PS4func() {
    local lineno="$1"
    local i f=''
    local c="\033[0;36m" y="\033[0;33m" n="\033[0m"
    local d=$((${#FUNCNAME[@]}-2))

    if [[ $lineno == 1 ]]
    then lineno=0
    fi

    for ((i=d; i>0; i--))
    do printf -v f "%s%s()" "$f" "${FUNCNAME[i]}"
    done

    printf "$y%s:%04d$c%s$n " "${BASH_SOURCE[1]##*/}" "$lineno" "$f"
}
if [[ $debug == "yes" ]]; then
    PS4='\r$(PS4func $LINENO)'
    set -o xtrace
fi


# Shell Colors
set_shell_colors(){ 
    if [[ $color != "no" ]]; then
        #Black='\e[0;30m'   # ${Black}
        Red='\e[0;31m'      # ${Red}
        #Green='\e[0;32m'   # ${Green}
        Yellow='\e[0;33m'   # ${Yellow}
        #Blue='\e[0;34m'    # ${Blue}
        #Purple='\e[0;35m'  # ${Purple}
        Cyan='\e[0;36m'     # ${Cyan}
        #White='\e[0;37m'   # ${White}
        Error='\e[41m'      # ${Error}
        Warn='\e[47;31m'    # ${Warn}
        Off='\e[0m'         # ${Off}
    else
        echo ""  # For task scheduler email readability
        #Black=""
        Red=""
        #Green=""
        Yellow=""
        #Blue=""
        #Purple=""
        Cyan=""
        #White=""
        Error=""
        Warn=""
        Off=""
    fi
}

set_shell_colors


# Check script is running as root
if [[ $( whoami ) != "root" ]]; then
    ding
    #echo -e "${Error}ERROR${Off} This script must be run as sudo or root!"
    echo -e "ERROR This script must be run as sudo or root!"
    exit 1
fi


detect_scheduler(){ 
    # Sets scheduler_type to: shutdown | bootup | manual | timed | triggered | cron
    # SYNO.Core.TaskS is manually run scheduled task
    # synoschedtask is scheduled task run on a time schedule
    # SYNO.Core.Event is triggered scheduled task (boot-up, shutdown) run manually
    # esynoscheduler is triggered scheduled task (boot-up, shutdown) run at shutdown or boot-up
    local pid=$PPID comm cmdline
    scheduler_type=""
    while [[ "$pid" != "1" && -n "$pid" ]]; do
        comm=$(ps -p "$pid" -o comm=)
        cmdline=$(tr '\0' ' ' < /proc/"$pid"/cmdline 2>/dev/null)
        if [[ $comm == "esynoscheduler" && $cmdline == *"event=shutdown"* ]]; then
            scheduler_type="shutdown"; return 0
        elif [[ $comm == "esynoscheduler" && $cmdline == *"event=bootup"* ]]; then
            scheduler_type="bootup"; return 0
        else
            case "$comm" in
                SYNO.Core.TaskS)  scheduler_type="manual"; return 0 ;;
                synoschedtask)    scheduler_type="timed"; return 0 ;;
                SYNO.Core.Event)  scheduler_type="triggered"; return 0 ;;  # Manually run bootup/shutdown schedule
                crond)            scheduler_type="cron"; return 0 ;;
            esac
        fi
        pid=$(ps -p "$pid" -o ppid= | tr -d ' ')
    done
    return 1
}

# Get DSM major version
dsm=$(/usr/syno/bin/synogetkeyvalue /etc.defaults/VERSION majorversion)
if [[ $dsm -gt "6" ]]; then
    version="_v$dsm"
fi

# Get DSM major and minor version
major=$(/usr/syno/bin/synogetkeyvalue /etc.defaults/VERSION majorversion)
minor=$(/usr/syno/bin/synogetkeyvalue /etc.defaults/VERSION minorversion)
dsmversion="$major$minor"

# Get Synology model
modelname=$(/usr/syno/bin/synogetkeyvalue /etc.defaults/synoinfo.conf upnpmodelname)
# Fallback for systems where upnpmodelname is unavailable
if [[ -z "$modelname" && -f /proc/sys/kernel/syno_hw_version ]]; then
    modelname=$(cat /proc/sys/kernel/syno_hw_version 2>/dev/null || echo "")
    # Check for dodgy characters after model number
    if [[ ${modelname,,} =~ 'pv10-j'$ ]]; then  # GitHub issue #10
        modelname=${modelname%??????}+          # replace last 6 chars with +
    elif [[ ${modelname} =~ '-j'$ ]]; then      # GitHub issue #2
        modelname=${modelname%??}               # remove last 2 chars
    fi
fi
# Convert model to lower case
model=${modelname,,}

# Get CPU platform_name
#platform_name=$(/usr/syno/bin/synogetkeyvalue /etc.defaults/synoinfo.conf platform_name)

# Get CPU arch
arch="$(uname -m)"


# Show script version
#echo -e "$script $scriptver\ngithub.com/$repo\n"
echo "$script $scriptver"

# Get DSM full version
productversion=$(/usr/syno/bin/synogetkeyvalue /etc.defaults/VERSION productversion)
buildphase=$(/usr/syno/bin/synogetkeyvalue /etc.defaults/VERSION buildphase)
buildnumber=$(/usr/syno/bin/synogetkeyvalue /etc.defaults/VERSION buildnumber)
smallfixnumber=$(/usr/syno/bin/synogetkeyvalue /etc.defaults/VERSION smallfixnumber)

# Show DSM full version and model
if [[ $buildphase == GM ]]; then buildphase=""; fi
if [[ $smallfixnumber -gt "0" ]]; then smallfix="-$smallfixnumber"; fi
#echo "$model $arch DSM $productversion-$buildnumber$smallfix $buildphase"
echo "$modelname $arch DSM $productversion-$buildnumber$smallfix $buildphase"


# Get StorageManager version
storagemgrver=$(/usr/syno/bin/synopkg version StorageManager)
# Show StorageManager version
if [[ $storagemgrver ]]; then echo -e "- StorageManager $storagemgrver"; fi

# Get SynoOnlinePack version
if [[ $dsmversion -gt "72" ]]; then
    # Is DSM 7.3 or later
    if [[ -f /var/packages/SynoOnlinePack_v3/INFO ]]; then
        SOPinfo="/var/packages/SynoOnlinePack_v3/INFO"
        v2="_v3"
    elif [[ -f /var/packages/SynoOnlinePack_v2/INFO ]]; then
        SOPinfo="/var/packages/SynoOnlinePack_v2/INFO"
        v2="_v2"
    else
        SOPinfo="/var/packages/SynoOnlinePack/INFO"
    fi
    if [[ -f "$SOPinfo" ]]; then
        SOPpkgver="$(/usr/syno/bin/synogetkeyvalue $SOPinfo version)"
        #echo -e "SynoOnlinePack$v2 version $SOPpkgver\n"
        echo "- SynoOnlinePack$v2 version $SOPpkgver"
    else
        echo "- SynoOnlinePack$v2 version not found"
    fi
#else
#    echo ""
fi

# Show host drive db version
if [[ -f "/var/lib/disk-compatibility/${model}_host_v7.version" ]]; then
    echo -n "- ${model}_host_v7 version "
    cat "/var/lib/disk-compatibility/${model}_host_v7.version"
    echo -e "\n"
fi
if [[ -f "/var/lib/disk-compatibility/${model}_host.version" ]]; then
    echo -n "- ${model}_host version "
    cat "/var/lib/disk-compatibility/${model}_host.version"
    echo -e "\n"
fi


# Show options used
if [[ ${#args[@]} -gt "0" ]]; then
    echo "- Using options: ${args[*]}"
fi

if [[ $dsmversion -ge "74" ]]; then
    if [[ "${args[*]}" =~ "--force" ]]; then
        echo "- Ignoring option --force because DSM is 7.4 or later"    
    elif [[ "${args[*]}" =~ "-f" ]]; then
        echo "- Ignoring option -f because DSM is 7.4 or later"    
    fi
    force=""
fi

#echo ""  # To keep output readable


# Check if script is running in an interactive shell or from schedule
if [[ -t 1 ]]; then  # Running in terminal
    echo "- Running in an interactive shell (user terminal)"
else
    # Check if running via task scheduler
    if detect_scheduler; then
        sch_task="yes"
        color="no"
        set_shell_colors
    fi
    if [[ $sch_task == "yes" && $scheduler_type == "triggered" ]]; then
        echo "- Running from a manually run boot-up or shutdown scheduled task"
    elif [[ $sch_task == "yes" && -z $scheduler_type ]]; then
        echo "- Running from an unknown type scheduled task"
    elif [[ $sch_task == "yes" ]]; then
        echo "- Running from a $scheduler_type scheduled task"
    fi

    if [[ $sch_task == "yes" && $scheduler_type != "bootup" && $scheduler_type != "triggered" ]]; then
        echo "- WARNING: Create a Triggered (Boot-up) task so the changes are reapplied after a DSM update."
    fi
fi


# shellcheck disable=SC2317  # Don't warn about unreachable commands in this function
pause(){ 
    # When debugging insert pause command where needed
    read -s -r -n 1 -p "Press any key to continue..."
    read -r -t 0.1 -s -e --  # Silently consume all input
    stty echo echok  # Ensure read didn't disable echoing user input
    echo -e "\n"
}


#------------------------------------------------------------------------------
# Check latest release with GitHub API

syslog_set(){ 
    if [[ ${1,,} == "info" || ${1,,} == "warn" || ${1,,} == "err" ]]; then
        if [[ $autoupdate == "yes" ]]; then
            # Add entry to Synology system log
            /usr/syno/bin/synologset1 sys "$1" 0x11100000 "$2"
        fi
    fi
}


# Get latest release info
# Curl timeout options:
# https://unix.stackexchange.com/questions/94604/does-curl-have-a-timeout
release=$(curl --silent -m 10 --connect-timeout 5 \
    "https://api.github.com/repos/$repo/releases/latest")

# Release version
tag=$(echo "$release" | grep '"tag_name":' | sed -E 's/.*"([^"]+)".*/\1/')
shorttag="${tag:1}"

# Release published date
published=$(echo "$release" | grep '"published_at":' | sed -E 's/.*"([^"]+)".*/\1/')
published="${published:0:10}"
published=$(date -d "$published" '+%s')

# Today's date
now=$(date '+%s')

# Days since release published
age=$(((now - published)/(60*60*24)))


# Get script location
# https://stackoverflow.com/questions/59895/
source=${BASH_SOURCE[0]}
while [ -L "$source" ]; do # Resolve $source until the file is no longer a symlink
    scriptpath=$( cd -P "$( dirname "$source" )" >/dev/null 2>&1 && pwd )
    source=$(readlink "$source")
    # If $source was a relative symlink, we need to resolve it
    # relative to the path where the symlink file was located
    [[ $source != /* ]] && source=$scriptpath/$source
done
scriptpath=$( cd -P "$( dirname "$source" )" >/dev/null 2>&1 && pwd )
scriptfile=$( basename -- "$source" )
echo "- Running from: ${scriptpath}/$scriptfile"

#echo "Script location: $scriptpath"  # debug
#echo "Source: $source"               # debug
#echo "Script filename: $scriptfile"  # debug

#echo "tag: $tag"              # debug
#echo "scriptver: $scriptver"  # debug


cleanup_tmp(){ 
    cleanup_err=

    # Delete downloaded .tar.gz file
    if [[ -f "/tmp/$script-$shorttag.tar.gz" ]]; then
        if ! rm "/tmp/$script-$shorttag.tar.gz"; then
            echo -e "${Error}ERROR${Off} Failed to delete"\
                "downloaded /tmp/$script-$shorttag.tar.gz!" >&2
            cleanup_err=1
        fi
    fi

    # Delete extracted tmp files
    if [[ -d "/tmp/$script-$shorttag" ]]; then
        if ! rm -r "/tmp/$script-$shorttag"; then
            echo -e "${Error}ERROR${Off} Failed to delete"\
                "downloaded /tmp/$script-$shorttag!" >&2
            cleanup_err=1
        fi
    fi

    # Add warning to DSM log
    if [[ $cleanup_err ]]; then
        syslog_set warn "$script update failed to delete tmp files"
    fi
}


if ! printf "%s\n%s\n" "$tag" "$scriptver" |
        sort --check=quiet --version-sort >/dev/null ; then
    echo -e "\n${Cyan}There is a newer version of this script available.${Off}"
    echo -e "Current version: ${scriptver}\nLatest version:  $tag"
    scriptdl="$scriptpath/$script-$shorttag"
    if [[ -f ${scriptdl}.tar.gz || -f ${scriptdl}.zip ]]; then
        # They have the latest version tar.gz downloaded but are using older version
        echo "You have the latest version downloaded but are using an older version"
        sleep 10
    elif [[ -d $scriptdl ]]; then
        # They have the latest version extracted but are using older version
        echo "You have the latest version extracted but are using an older version"
        sleep 10
    else
        if [[ $autoupdate == "yes" ]]; then
            if [[ $age -gt "$delay" || $age -eq "$delay" ]]; then
                echo "Downloading $tag"
                reply=y
            else
                echo "Skipping as $tag is less than $delay days old."
            fi
        else
            echo -e "${Cyan}Do you want to download $tag now?${Off} [y/n]"
            read -r -t 30 reply
        fi

        if [[ ${reply,,} == "y" ]]; then
            # Delete previously downloaded .tar.gz file and extracted tmp files
            cleanup_tmp

            if cd /tmp; then
                url="https://github.com/$repo/archive/refs/tags/$tag.tar.gz"
                if ! curl -JLO -m 30 --connect-timeout 5 "$url"; then
                    echo -e "${Error}ERROR${Off} Failed to download"\
                        "$script-$shorttag.tar.gz!"
                    syslog_set warn "$script $tag failed to download"
                else
                    if [[ -f /tmp/$script-$shorttag.tar.gz ]]; then
                        # Extract tar file to /tmp/<script-name>
                        if ! tar -xf "/tmp/$script-$shorttag.tar.gz" -C "/tmp"; then
                            echo -e "${Error}ERROR${Off} Failed to"\
                                "extract $script-$shorttag.tar.gz!"
                            syslog_set warn "$script failed to extract $script-$shorttag.tar.gz!"
                        else
                            # Set script sh files as executable
                            if ! chmod a+x "/tmp/$script-$shorttag/"*.sh ; then
                                permerr=1
                                echo -e "${Error}ERROR${Off} Failed to set executable permissions"
                                syslog_set warn "$script failed to set permissions on $tag"
                            fi

                            # Copy new script sh file to script location
                            if ! cp -p "/tmp/$script-$shorttag/${scriptname}.sh" "${scriptpath}/${scriptfile}";
                            then
                                copyerr=1
                                echo -e "${Error}ERROR${Off} Failed to copy"\
                                    "$script-$shorttag sh file(s) to:\n $scriptpath/${scriptfile}"
                                syslog_set warn "$script failed to copy $tag to script location"
                            fi

                            # Copy new script companion sh file to script location
                            if ! cp -p "/tmp/$script-$shorttag/syno_hdd_shutdown.sh" "${scriptpath}/syno_hdd_shutdown.sh";
                            then
                                copyerr=1
                                echo -e "${Error}ERROR${Off} Failed to copy"\
                                    "$script-$shorttag sh file(s) to:\n $scriptpath/syno_hdd_shutdown.sh"
                                syslog_set warn "$script failed to copy syno_hdd_shutdown.sh to script location"
                            fi

                            # Copy new syno_hdd_vendor_ids.txt file
                            vidstxt="syno_hdd_vendor_ids.txt"
                            if [[ $scriptpath =~ /volume* ]]; then
                                if [[ ! -f "$scriptpath/$vidstxt" ]]; then  # Don't overwrite file
                                    # Copy new syno_hdd_vendor_ids.txt file to script location
                                    if ! cp -p "/tmp/$script-$shorttag/$vidstxt" "$scriptpath"; then
                                        if [[ $autoupdate != "yes" ]]; then copyerr=1; fi
                                        echo -e "${Error}ERROR${Off} Failed to copy"\
                                            "$script-$shorttag/$vidstxt to:\n $scriptpath"
                                    else
                                        # Set permissions on syno_hdd_vendor_ids.txt
                                        if ! chmod 755 "$scriptpath/$vidstxt"; then
                                            if [[ $autoupdate != "yes" ]]; then permerr=1; fi
                                            echo -e "${Error}ERROR${Off} Failed to set permissions on:"
                                            echo "$scriptpath/$vidstxt"
                                        fi
                                        vids_txt=", syno_hdd_vendor_ids.txt"
                                    fi
                                fi
                            fi

                            # Copy new CHANGES.txt file to script location (if script on a volume)
                            if [[ $scriptpath =~ /volume* ]]; then
                                # Set permissions on CHANGES.txt
                                if ! chmod 664 "/tmp/$script-$shorttag/CHANGES.txt"; then
                                    permerr=1
                                    echo -e "${Error}ERROR${Off} Failed to set permissions on:"
                                    echo "$scriptpath/CHANGES.txt"
                                fi

                                # Copy new CHANGES.txt file to script location
                                if ! cp -p "/tmp/$script-$shorttag/CHANGES.txt"\
                                    "${scriptpath}/${scriptname}_CHANGES.txt";
                                then
                                    if [[ $autoupdate != "yes" ]]; then copyerr=1; fi
                                    echo -e "${Error}ERROR${Off} Failed to copy"\
                                        "$script-$shorttag/CHANGES.txt to:\n $scriptpath"
                                else
                                    changestxt=" and changes.txt"
                                fi
                            fi

                            # Delete downloaded tmp files
                            cleanup_tmp

                            # Notify of success (if there were no errors)
                            if [[ $copyerr != 1 && $permerr != 1 ]]; then
                                echo -e "\n$tag ${scriptfile}$vids_txt$changestxt downloaded to: ${scriptpath}\n"
                                syslog_set info "$script successfully updated to $tag"

                                # Reload script
                                printf -- '-%.0s' {1..79}; echo  # print 79 -
                                exec "${scriptpath}/$scriptfile" "${args[@]}"
                            else
                                syslog_set warn "$script update to $tag had errors"
                            fi
                        fi
                    else
                        echo -e "${Error}ERROR${Off}"\
                            "/tmp/$script-$shorttag.tar.gz not found!"
                        #ls /tmp | grep "$script"  # debug
                        syslog_set warn "/tmp/$script-$shorttag.tar.gz not found"
                    fi
                fi
                cd "$scriptpath" || echo -e "${Error}ERROR${Off} Failed to cd to script location!"
            else
                echo -e "${Error}ERROR${Off} Failed to cd to /tmp!"
                syslog_set warn "$script update failed to cd to /tmp"
            fi
        fi
    fi
fi


# Warn if script located on M.2 drive
# Print the kernel name (dm-N) of the device-mapper device called $1
dm_kname(){ 
    local d
    for d in /sys/block/dm-*; do
        if [[ -r $d/dm/name ]] && [[ $(<"$d/dm/name") == "$1" ]]; then
            echo "${d##*/}"
            return
        fi
    done
}

# Print the md device(s) underneath a kernel block device name (dm-N or mdN),
# following any dm / LVM / cachedev / synorbd layers.
# For a cachedev_N it only follows the volume's disk device, not the SSD cache.
get_md(){ 
    local s name disk lvname vg lv k
    if [[ $1 == md* ]]; then
        echo "$1"
        return
    fi
    [[ -r /sys/block/$1/dm/name ]] && name=$(<"/sys/block/$1/dm/name")
    if [[ $name == cachedev_* ]]; then
        # "ssd dev (/dev/shared_cache_vg1/alloc_cache_1), disk dev (/dev/vg1/volume_1) ..."
        disk=$(dmsetup table "$name" 2>/dev/null | sed -n 's/.*disk dev (\([^)]*\)).*/\1/p' | head -n 1)
        lvname=""
        case "$disk" in
            /dev/md*)     get_md "${disk##*/}"; return ;;
            /dev/mapper/*) lvname="${disk##*/}" ;;
            /dev/*/*)     vg="${disk#/dev/}"; vg="${vg%%/*}"; lv="${disk##*/}"
                          lvname="${vg//-/--}-${lv//-/--}" ;;  # dm names double any hyphens
        esac
        if [[ $lvname ]]; then
            k=$(dm_kname "$lvname")
            if [[ $k ]]; then
                get_md "$k"
                return
            fi
        fi
        # Couldn't work out the disk device so fall through and follow all slaves
    fi
    for s in /sys/block/"$1"/slaves/*; do
        [[ -e $s ]] && get_md "${s##*/}"
    done
}

# Print the md device(s) underneath /volumeN
# Works for LVM, non-LVM (cachedev on md), SHR, encrypted and plain md volumes
vol_md(){ 
    local src name k
    src=$(df --output=source "/$1" | sed 1d)  # sed 1d = delete first line
    name=$(basename "$(readlink -f "$src")")
    if [[ $name != md* ]] && [[ $name != dm-* ]]; then
        # /dev/mapper/cachedev_0 or /dev/vg1/volume_1 --> dm-N
        k=$(dm_kname "$name")
        [[ $k ]] && name="$k"
    fi
    get_md "$name"
}

# Return 0 if /volumeN is on an NVMe md array
is_nvme_vol(){ 
    local md
    for md in $(vol_md "$1"); do
        grep -E "^${md} " /proc/mdstat | grep -q nvme && return 0
    done
    return 1
}

script_root="${scriptpath#/*}"
script_root="${script_root%%/*}"
if [[ $script_root =~ ^volume[0-9]+$ ]] && is_nvme_vol "$script_root"; then
    ding
    echo -e "\n${Yellow}WARNING${Off} Don't store this script on an NVMe volume!"
    exit 3
fi


#------------------------------------------------------------------------------
# Set file variables

if [[ -f /etc.defaults/model.dtb ]]; then  # Is device tree model
    # Get syn_hw_revision, r1 or r2 etc (or just a linefeed if not a revision)
    hwrevision=$(cat /proc/sys/kernel/syno_hw_revision)

    # If syno_hw_revision is r1 or r2 it's a real Synology,
    # and I need to edit model_rN.dtb instead of model.dtb
    if [[ $hwrevision =~ r[0-9] ]]; then
        #echo "hwrevision: $hwrevision"  # debug
        hwrev="_$hwrevision"
    fi

    dtb_file="/etc.defaults/model${hwrev}.dtb"
    dtb2_file="/etc/model${hwrev}.dtb"
    #dts_file="/etc.defaults/model${hwrev}.dts"
    dts_file="/tmp/model${hwrev}.dts"
fi

adapter_cards="/usr/syno/etc.defaults/adapter_cards.conf"
adapter_cards2="/usr/syno/etc/adapter_cards.conf"
dbpath=/var/lib/disk-compatibility/
synoinfo="/etc.defaults/synoinfo.conf"
synoinfo2="/etc/synoinfo.conf"

if [[ $buildnumber -gt 64570 ]]; then
    # DSM 7.2.1 and later
    #strgmgr="/var/packages/StorageManager/target/ui/storage_panel.js"
    strgmgr="/usr/local/packages/@appstore/StorageManager/ui/storage_panel.js"
elif [[ $buildnumber -ge 42962 ]]; then
    # DSM 7.1.1 to 7.2
    strgmgr="/usr/syno/synoman/webman/modules/StorageManager/storage_panel.js"
fi
vidfile="/usr/syno/etc.defaults/pci_vendor_ids.conf"
vidfile2="/usr/syno/etc/pci_vendor_ids.conf"

reboot_file="${scriptpath}/syno_hdd_reboot.txt"
if [[ ! -f "$reboot_file" ]]; then
    echo "Do NOT delete this file!" > "$reboot_file"
    echo "It is used to track if DSM has updated." >> "$reboot_file"
    /usr/syno/bin/synosetkeyvalue "$reboot_file" dsm_build "$buildnumber"
fi


set_writemostly(){ 
    # $1 is writemostly or -writemostly
    # $2 is sata1 or sas1 or sda etc
    local model
    # Show drive model
    model="$(xargs < /sys/block/"${2}"/device/model)"
    echo -e "${Yellow}$model${Off}"

    if [[ ${1::2} == "sd" ]]; then
        # sda etc
        # md0 DSM system partition
        if [[ -d /sys/block/md0/md/dev-"${2}"1 ]]; then
            echo "$1" > /sys/block/md0/md/dev-"${2}"1/state
            # Show setting
            echo -n "  $2 DSM partition:  "
            cat /sys/block/md0/md/dev-"${2}"1/state
        fi

        # md1 DSM swap partition
        if [[ -d /sys/block/md1/md/dev-"${2}"2 ]]; then
            echo "$1" > /sys/block/md1/md/dev-"${2}"2/state
            # Show setting
            echo -n "  $2 Swap partition: "
            cat /sys/block/md1/md/dev-"${2}"2/state
        fi
    else
        # sata1 or sas1 etc
        # md0 DSM system partition
        if [[ -d /sys/block/md0/md/dev-"${2}"p1 ]]; then
            echo "$1" > /sys/block/md0/md/dev-"${2}"p1/state
            # Show setting
            echo -n "  $2 DSM partition:  "
            cat /sys/block/md0/md/dev-"${2}"p1/state
        fi

        # md1 DSM swap partition
        if [[ -d /sys/block/md1/md/dev-"${2}"p2 ]]; then
            echo "$1" > /sys/block/md1/md/dev-"${2}"p2/state
            # Show setting
            echo -n "  $2 Swap partition: "
            cat /sys/block/md1/md/dev-"${2}"p2/state
        fi
    fi
}


#------------------------------------------------------------------------------
# Restore changes from backups

dec_version(){
    local f="$1" v
    v="$(<"$f")"
    if [[ $v =~ ^[0-9]+$ && $((10#$v)) -gt 0 ]]; then
        printf '%s' "$((10#$v - 1))" > "$f"
        [[ "$(<"$f")" == "$((10#$v - 1))" ]]
    else
        return 1
    fi
}

if [[ $restore == "yes" ]]; then
    restoreerr=0
    readarray -t dbbakfiles < <(find "$dbpath" -maxdepth 1 \( -name "*.db.new.bakdb" -o -name "*.db.bakdb" \) ! -name "rule_*" | sort)

    echo ""
    if [[ ${#dbbakfiles[@]} -gt "0" || -f ${synoinfo}.bak ||\
        -f ${dtb_file}.bak || -f ${adapter_cards}.bak ]] ; then

        # Restore synoinfo.conf from backup
        if [[ -f ${synoinfo}.bak ]]; then
            keyvalues=("support_disk_compatibility" "support_memory_compatibility")
            keyvalues+=("mem_max_mb" "supportnvme" "support_m2_pool" "support_wdda")
            for v in "${!keyvalues[@]}"; do
                defaultval="$(/usr/syno/bin/synogetkeyvalue ${synoinfo}.bak "${keyvalues[v]}")"
                currentval="$(/usr/syno/bin/synogetkeyvalue ${synoinfo} "${keyvalues[v]}")"
                if [[ $currentval != "$defaultval" ]]; then
                    if /usr/syno/bin/synosetkeyvalue "$synoinfo" "${keyvalues[v]}" "$defaultval";
                    then
                        echo "Restored ${keyvalues[v]} = $defaultval"
                    else
                        restoreerr=$((restoreerr +1))
                        echo -e "${Error}ERROR${Off} Failed to restore ${keyvalues[v]} = $defaultval"
                    fi
                fi
            done
        fi

        # Restore support_m2_pool in /etc/synoinfo.conf from backup
        if [[ -f ${synoinfo}.bak ]]; then
            defaultval="$(/usr/syno/bin/synogetkeyvalue ${synoinfo}.bak support_m2_pool)"
            currentval="$(/usr/syno/bin/synogetkeyvalue ${synoinfo2} support_m2_pool)"
            if [[ $currentval != "$defaultval" ]]; then
                if /usr/syno/bin/synosetkeyvalue "$synoinfo2" support_m2_pool "$defaultval"; then
                    echo "Restored support_m2_pool = $defaultval in $synoinfo2"
                else
                    restoreerr=$((restoreerr +1))
                    echo -e "${Error}ERROR${Off} Failed to restore support_m2_pool = $defaultval in $synoinfo2"
                fi
            fi
        fi

        # Delete "drive_db_test_url=127.0.0.1" line (and line break) from synoinfo.conf
        sed -i "/drive_db_test_url=*/d" "$synoinfo"
        sed -i "/drive_db_test_url=*/d" /etc/synoinfo.conf

        # Get SynoOnlinePack INFO path if it exists
        if [[ -f /var/packages/SynoOnlinePack_v3/INFO ]]; then
            SOPinfo="/var/packages/SynoOnlinePack_v3/INFO"
        elif [[ -f /var/packages/SynoOnlinePack_v2/INFO ]]; then
            SOPinfo="/var/packages/SynoOnlinePack_v2/INFO"
        else
            SOPinfo="/var/packages/SynoOnlinePack/INFO"
        fi

        # Restore SynoOnlinePack version previously edited because 
        if [[ $dsmversion -ge "73" ]]; then
            # Is DSM 7.3 or later
            SOPpkgver="$(/usr/syno/bin/synogetkeyvalue $SOPinfo version)"

            # Re-enable drive db updates
            if [[ ${SOPpkgver:0:4} == "9999" ]]; then
                # Remove 9999 from version
                /usr/syno/bin/synosetkeyvalue "$SOPinfo" version "${SOPpkgver:4}"

                # Check if we re-enabled drive db auto updates
                SOPpkgver2="$(/usr/syno/bin/synogetkeyvalue $SOPinfo version)"
                if [[ ${SOPpkgver2:0:4} != "9999" ]]; then
                    echo -e "Re-enabled drive db auto updates."
                else
                    restoreerr=$((restoreerr +1))
                    echo -e "${Error}ERROR${Off} Failed to enable drive db auto updates!"
                fi
            else
                echo -e "Drive db auto updates already enabled."
            fi
        fi

        # Update to latest drive databases from Synology
        if [[ $dsmversion -ge "72" ]]; then
            # Is DSM 7.2 or later
            SOPpkgver="$(/usr/syno/bin/synogetkeyvalue "$SOPinfo" version)"
            # Decrease the version so DSM sees a newer drive db is available
            if [[ $SOPpkgver =~ ^[0-9]+$ && $((10#$SOPpkgver)) -gt 0 ]]; then
                /usr/syno/bin/synosetkeyvalue "$SOPinfo" version "$((10#$SOPpkgver - 1))"
            else
                restoreerr=$((restoreerr +1))
                echo -e "${Error}ERROR${Off} Unexpected SynoOnlinePack version: $SOPpkgver"
            fi
        fi

        # Restore adapter_cards.conf from backup
        # /usr/syno/etc.defaults/adapter_cards.conf
        if [[ -f ${adapter_cards}.bak ]]; then
            if cp -p "${adapter_cards}.bak" "${adapter_cards}"; then
                echo "Restored ${adapter_cards}"
            else
                restoreerr=$((restoreerr +1))
                echo -e "${Error}ERROR${Off} Failed to restore ${adapter_cards}!\n"
            fi
            # /usr/syno/etc/adapter_cards.conf
            if cp -p "${adapter_cards}.bak" "${adapter_cards2}"; then
                echo -e "Restored ${adapter_cards2}"
            else
                restoreerr=$((restoreerr +1))
                echo -e "${Error}ERROR${Off} Failed to restore ${adapter_cards2}!\n"
            fi

            # Make sure they don't lose E10M20-T1 network connection
            modelrplowercase=${modelname//RP/rp}
            /usr/syno/bin/set_section_key_value ${adapter_cards} E10M20-T1_sup_nic "$modelrplowercase" yes
            /usr/syno/bin/set_section_key_value ${adapter_cards2} E10M20-T1_sup_nic "$modelrplowercase" yes
        fi

        # Restore model.dtb from backup
        if [[ -f ${dtb_file}.bak ]]; then
            # /etc.default/model.dtb
            if cp -p "${dtb_file}.bak" "${dtb_file}"; then
                echo "Restored ${dtb_file}"
            else
                restoreerr=$((restoreerr +1))
                echo -e "${Error}ERROR${Off} Failed to restore ${dtb_file}!\n"
            fi
            # Restore /etc/model.dtb from /etc.default/model.dtb
            if cp -p "${dtb_file}.bak" "${dtb2_file}"; then
                echo -e "Restored ${dtb2_file}"
            else
                restoreerr=$((restoreerr +1))
                echo -e "${Error}ERROR${Off} Failed to restore ${dtb2_file}!\n"
            fi
        fi

        # Restore storage_panel.js from backup
        if [[ $buildnumber -gt 64570 ]]; then
            # DSM 7.2.1 and later
            strgmgrver="$(/usr/syno/bin/synopkg version StorageManager)"
        elif [[ $buildnumber -ge 42962 ]]; then
            # DSM 7.1.1 to 7.2
            strgmgrver="${buildnumber}${smallfixnumber}"
        fi
        if [[ -f "${strgmgr}.$strgmgrver" ]]; then
            if cp -p "${strgmgr}.$strgmgrver" "$strgmgr"; then
                echo "Restored $(basename -- "$strgmgr")"
            else
                restoreerr=$((restoreerr +1))
                echo -e "${Error}ERROR${Off} Failed to restore $(basename -- "$strgmgr")!\n"
            fi
        else
            echo "No backup of $(basename -- "$strgmgr") found."
        fi

        # Restore .db files from .bakdb backups
        echo ""
        for f in "${!dbbakfiles[@]}"; do
            replaceme="${dbbakfiles[f]%.bakdb}"  # Remove .bakdb
            if cp -p "${dbbakfiles[f]}" "$replaceme"; then
                echo "Restored $(basename -- "$replaceme")"
            else
                restoreerr=$((restoreerr +1))
                echo -e "${Error}ERROR${Off} Failed to restore $(basename -- "$replaceme")!\n"
            fi
        done

        # Delete any .dbr, .db.newr and .bakver files left by previous script versions
        for f in "${dbpath}"*dbr; do
            if [[ -f $f ]]; then
                rm "$f" >/dev/null
            fi
        done
        for f in "${dbpath}"*db.newr; do
            if [[ -f $f ]]; then
                rm "$f" >/dev/null
            fi
        done
        for f in "${dbpath}"*bakver; do
            if [[ -f $f ]]; then
                rm "$f" >/dev/null
            fi
        done

        # Update .db files from Synology
        echo -e "\nUpdating .db files from Synology"

        if [[ $dsmversion -lt "72" ]]; then
            verfile7="${dbpath}${model}_host_v7.version"
            [[ -f $verfile7 ]] && origver7="$(<"$verfile7")"
            verfile6="${dbpath}${model}_host.version"
            [[ -f $verfile6 ]] && origver6="$(<"$verfile6")"
            for f in "${dbpath}"*.version; do
                if [[ ! "$(basename "$f")" =~ rule ]]; then
                    [[ -f $f ]] || continue
                    dec_version "$f" || {
                        restoreerr=$((restoreerr + 1))
                        echo -e "${Error}ERROR${Off} Failed to lower $(basename -- "$f")"
                    }
                fi
            done
        fi

        timeout -k 5 60 /usr/syno/bin/syno_disk_db_update --update
        rc=$?

        if [[ $dsmversion -ge "72" ]]; then
            # Is DSM 7.2 or later
            newver="$(/usr/syno/bin/synogetkeyvalue "$SOPinfo" version)"
            if [[ $newver =~ ^[0-9]+$ && $((10#$newver)) -ge $((10#$SOPpkgver)) ]]; then
                echo "Updated .db files from Synology"
            else
                restoreerr=$((restoreerr + 1))
                echo -e "${Error}ERROR${Off} Drive database update failed or timed out (exit $rc)"
            fi
        else
            hostokay=0
            mayberestoreerr=0

            if [[ -f $verfile7 ]]; then
                newver="$(<"$verfile7")"
                if [[ $newver =~ ^[0-9]+$ && $((10#$newver)) -ge $((10#$origver7)) ]]; then
                    echo "Updated v7.db files from Synology"
                    hostokay=$((hostokay + 1))
                fi
            else
                mayberestoreerr=$((mayberestoreerr + 1))
            fi

            if [[ -f $verfile6 ]]; then
                newver="$(<"$verfile6")"
                if [[ $newver =~ ^[0-9]+$ && $((10#$newver)) -ge $((10#$origver6)) ]]; then
                    echo "Updated .db files from Synology"
                    hostokay=$((hostokay + 1))
                fi
            else
                mayberestoreerr=$((mayberestoreerr + 1))
            fi

            if [[ "$mayberestoreerr" -eq 2 ]]; then
                restoreerr=$((restoreerr + 1))
                echo -e "${Error}ERROR${Off} No ${model}_host_v7.version or ${model}_host.version to check the update"
                echo -e "${Error}ERROR${Off} Could not verify the drive database restored (exit $rc)"
            elif [[ ! "$hostokay" -gt 0 ]]; then
                restoreerr=$((restoreerr + 1))
                rc_show=""
                [[ $rc -gt 0 ]] && rc_show="(exit $rc)"
                echo -e "${Error}ERROR${Off} Drive database restore failed or timed out $rc_show"
            fi
        fi

        # Enable SynoMemCheck.service if disabled
        memcheck="/usr/lib/systemd/system/SynoMemCheck.service"
        if [[ $(/usr/syno/bin/synogetkeyvalue "$memcheck" ExecStart) == "/bin/true" ]]; then
            /usr/syno/bin/synosetkeyvalue "$memcheck" ExecStart /usr/syno/bin/syno_mem_check
        fi

        # Restore writemostly if set
        if [[ $ssd_restore == "yes" ]]; then
            # Get array of internal drives
            readarray -t internal_drives < <(/usr/syno/bin/synodisk --enum -t internal | grep 'Disk path' | cut -d"/" -f3)

            # Restore all internal drives to just in_sync
            echo -e "\nRestoring internal drive's state"
            for idrive in "${internal_drives[@]}"; do
                md0="/sys/block/md0/md/dev-"
                md1="/sys/block/md1/md/dev-"
                if [[ ${idrive::2} == "sd" ]]; then
                    # sda etc
                    # Check DSM system and swap partitions
                    if grep -q "write_mostly" "${md0}$idrive"1/state ||\
                        grep -q "write_mostly" "${md1}$idrive"2/state; then 
                        set_writemostly -writemostly "$idrive"
                    fi
                else
                    # sata1 or sas1 etc
                    # Check DSM system and swap partitions
                    if grep -q "write_mostly" "${md0}$idrive"p1/state ||\
                        grep -q "write_mostly" "${md1}$idrive"p2/state; then 
                        set_writemostly -writemostly "$idrive"
                    fi
                fi
            done
        fi

        if [[ "$restoreerr" == 0 ]]; then
            echo -e "\nRestore successful."
            exit 0
        else
            echo -e "\nRestore had $restoreerr errors"
            exit 1
        fi

    else
        echo "Nothing to restore."
    fi
    exit 0
fi


#------------------------------------------------------------------------------
# Get list of installed SATA, SAS and M.2 NVMe/SATA drives,
# PCIe M.2 cards and connected Expansion Units.

vendor_from_id(){ 
    # Vendor ids missing in /usr/syno/etc.defaults/pci_vendor_ids.conf
    # $1 is vendor id
    # https://devicehunt.com/all-pci-vendors
    # https://pci-ids.ucw.cz/
    vendor=""
    case "${1,,}" in
        0x10ec) vendor=TEAMGROUP ;;
        0x025e) vendor=Solidigm ;;
        0x1458) vendor=Gigabyte ;;
        0x1462) vendor=MSI ;;
        0x196e) vendor=PNY ;;
        0x1987) vendor=Phison ;;
        0x1b1c) vendor=Corsair ;;
        0x1c5c) vendor="SK Hynix" ;;
        0x1cc4) vendor=UMIS ;;
        0x1cfa) vendor=Corsair ;;     # Memory only?
        0x1d97) vendor=SPCC/Lexar ;;  # 2 brands with same vid
        0x1dbe) vendor=ADATA ;;
        0x1e0f) vendor=KIOXIA ;;
        0x1e49) vendor=ZHITAI ;;
        0x1e4b) vendor=HS/MAXIO ;;    # 2 brands with same vid
        0x1f40) vendor=Netac ;;

        0x1bdc) vendor=Apacer;;
        0x0ed1) vendor=aigo ;;
        0x05dc) vendor=Lexar ;;
        0x1d79) vendor=Transcend;;
        *)
            # Get vendor from syno_hdd_vendor_ids.txt
            vidlist="$scriptpath/syno_hdd_vendor_ids.txt"
            if [[ -r "$vidlist" ]]; then
                val=$(/usr/syno/bin/synogetkeyvalue "$vidlist" "$1")
                if [[ -n "$val" ]]; then
                    vendor="$val"
                else
                    echo -e "\n${Yellow}WARNING${Off} No vendor found for vid $1" >&2
                    echo -e "You can add ${Cyan}$1${Off} and your drive's vendor to: " >&2
                    echo "$vidlist" >&2
                fi
            else
                echo -e "\n${Error}ERROR${Off} $vidlist not found!" >&2
            fi
        ;;
    esac
}

set_vendor(){ 
    # Add missing vendors to /usr/syno/etc.defaults/pci_vendor_ids.conf
    if [[ $vendor ]]; then
        # DS1817+, DS1517+, RS1219+, RS818+ don't have pci_vendor_ids.conf
        if [[ "$vidfile" ]]; then
            if ! grep -q "$vid" "$vidfile"; then
                /usr/syno/bin/synosetkeyvalue "$vidfile" "${vid,,}" "$vendor"
                val=$(/usr/syno/bin/synogetkeyvalue "$vidfile" "${vid,,}")
                if [[ $val == "${vendor}" ]]; then
                    echo -e "\nAdded $vendor to pci_vendor_ids" >&2
                else
                    echo -e "\nFailed to add $vendor to pci_vendor_ids!" >&2
                fi
            fi
            if ! grep -q "$vid" "$vidfile2"; then
                /usr/syno/bin/synosetkeyvalue "$vidfile2" "${vid,,}" "$vendor"
            fi

            # Add leading 0 to short vid (change 0x5dc to 0x05dc)
            if [[ ${#vid} -eq "5" ]]; then
                vid="0x0${vid: -3}"
            fi
            if ! grep -q "$vid" "$vidfile"; then
                /usr/syno/bin/synosetkeyvalue "$vidfile" "${vid,,}" "$vendor"
            fi
            if ! grep -q "$vid" "$vidfile2"; then
                /usr/syno/bin/synosetkeyvalue "$vidfile2" "${vid,,}" "$vendor"
            fi

        fi
    fi
}

get_vid(){ 
    # $1 is /dev/nvme0n1 etc
    if [[ $1 ]]; then
        vid=$(nvme id-ctrl "$1" | grep -E ^vid | awk '{print $NF}')
        if [[ $vid ]]; then
            val=$(/usr/syno/bin/synogetkeyvalue "$vidfile" "${vid,,}")
            if [[ -z $val ]]; then
                vendor_from_id "$vid" && set_vendor
            fi
        fi
    fi
}

fixdrivemodel(){ 
    # Remove " 00Y" from end of Samsung/Lenovo SSDs  # Github issue #13
    if [[ $1 =~ MZ.*' 00Y' ]]; then
        hdmodel=$(printf "%s" "$1" | sed 's/ 00Y.*//')
    fi

    # Brands that return "BRAND <model>" and need "BRAND " removed.
    if [[ $1 =~ ^[A-Za-z]{3,7}' '.* ]]; then
        # See  Smartmontools database in /var/lib/smartmontools/drivedb.db
        hdmodel=${hdmodel#"WDC "}       # Remove "WDC " from start of model name
        hdmodel=${hdmodel#"HGST "}      # Remove "HGST " from start of model name
        hdmodel=${hdmodel#"TOSHIBA "}   # Remove "TOSHIBA " from start of model name

        # Chinese brand?
        hdmodel=${hdmodel#"HCST "}      # Remove "HCST " from start of model name. Issue #389

        # Old drive brands
        hdmodel=${hdmodel#"Hitachi "}   # Remove "Hitachi " from start of model name
        hdmodel=${hdmodel#"SAMSUNG "}   # Remove "SAMSUNG " from start of model name
        hdmodel=${hdmodel#"FUJISTU "}   # Remove "FUJISTU " from start of model name
        
        # Remove any leading spaces
        hdmodel=$(echo "$hdmodel" | sed -e 's/^[[:space:]]*//')
    elif [[ $1 =~ ^'APPLE HDD '.* ]]; then
        # Old drive brands
        hdmodel=${hdmodel#"APPLE HDD "} # Remove "APPLE HDD " from start of model name
        
        # Remove any leading spaces
        hdmodel=$(echo "$hdmodel" | sed -e 's/^[[:space:]]*//')
    fi
}

get_size_gb(){ 
    # $1 is /sys/block/sata1 or /sys/block/nvme0n1 etc
    local disk_size_gb
    #disk_size_gb=$(/usr/syno/bin/synodisk --info /dev/"$(basename -- "$1")" 2>/dev/null | grep 'Total capacity' | awk '{print int($4 * 1.073741824)}')
    # Prevent 6 TB drives getting rounded up to 6001 !!!
    disk_size_gb=$(/usr/syno/bin/synodisk --info /dev/"$(basename -- "$1")" 2>/dev/null | grep 'Total capacity' | awk '{gb = $4 * 1.073741824; printf "%d\n", int(gb / 4 + 0.5) * 4}')
    echo "$disk_size_gb"
}

getdriveinfo(){ 
    # $1 is /sys/block/sata1 etc

    # Skip USB drives
    usb=$(grep "$(basename -- "$1")" /proc/mounts | grep "[Uu][Ss][Bb]" | cut -d" " -f1-2)
    if [[ ! $usb ]]; then

        # Get drive model
        hdmodel=$(cat "$1/device/model")
        #hdmodel=$(printf "%s" "$hdmodel" | xargs)  # trim leading and trailing white space (also replaces multiple spaces in model with 1 space)
        hdmodel="$(printf "%s" "$hdmodel" | sed 's/^[[:space:]]*//;s/[[:space:]]*$//')"  # trim leading and trailing white space

        # Fix dodgy model numbers
        fixdrivemodel "$hdmodel"

        # Get drive firmware version
        #fwrev=$(cat "$1/device/rev")
        #fwrev=$(printf "%s" "$fwrev" | xargs)  # trim leading and trailing white space

        device=/dev/"$(basename -- "$1")"
        #fwrev=$(/usr/syno/bin/syno_hdd_util --ssd_detect | grep "$device " | awk '{print $2}')      # GitHub issue #86, 87
        # Account for SSD drives with spaces in their model name/number
        fwrev=$(/usr/syno/bin/syno_hdd_util --ssd_detect | grep "$device " | awk '{print $(NF-3)}')  # GitHub issue #86, 87

        # Get firmware version with smartctl if $fwrev null
        # for M.2 SATA SSD and SAS drives. Github issue #407
        if [[ -z $fwrev ]]; then
            dev=/dev/"$(basename -- "$1")"
            fwrev=$(smartctl -a -d ata -T permissive "$dev" | grep -i firmware | awk '{print $NF}')
        fi

        # Get drive GB size
        size_gb=$(get_size_gb "$1")
        if [[ -n "$size_gb" ]]; then  # PR #187
            if [[ $hdmodel && $fwrev ]]; then
                if /usr/syno/bin/synodisk --enum -t cache | grep -q /dev/"$(basename -- "$1")"; then
                    # Is SATA M.2 SSD
                    nvmelist+=("${hdmodel},${fwrev},${size_gb}")
                else
                    hdlist+=("${hdmodel},${fwrev},${size_gb}")
                fi
                drivelist+=("${hdmodel}")
            fi
        fi
    fi
}

getm2info(){ 
    # $1 is /sys/block/nvme0n1 etc
    nvmemodel=$(cat "$1/device/model")
    #nvmemodel=$(printf "%s" "$nvmemodel" | xargs)  # trim leading and trailing white space (also replaces multiple spaces in model with 1 space)
    nvmemodel="$(printf "%s" "$nvmemodel" | sed 's/^[[:space:]]*//;s/[[:space:]]*$//')"  # trim leading and trailing white space
    if [[ $2 == "nvme" ]]; then
        nvmefw=$(cat "$1/device/firmware_rev")
    elif [[ $2 == "nvc" ]]; then
        nvmefw=$(cat "$1/device/rev")
    fi
    #nvmefw=$(printf "%s" "$nvmefw" | xargs)  # trim leading and trailing white space (also replaces multiple spaces in model with 1 space)
    nvmefw="$(printf "%s" "$nvmefw" | sed 's/^[[:space:]]*//;s/[[:space:]]*$//')"  # trim leading and trailing white space

    # Get drive GB size
    size_gb=$(get_size_gb "$1")

    if [[ $nvmemodel && $nvmefw ]]; then
        nvmelist+=("${nvmemodel},${nvmefw},${size_gb}")
        drivelist+=("${nvmemodel}")
    fi
}

getcardmodel(){ 
    # Get M.2 card model (if M.2 drives found)
    # $1 is /dev/nvme0n1 etc
    if [[ ${#nvmelist[@]} -gt "0" ]]; then
        cardmodel=$(/usr/syno/bin/synodisk --m2-card-model-get "$1")
        if [[ $cardmodel =~ M2D[0-9][0-9] ]]; then
            # M2 adaptor card
            if [[ -f "${model}_${cardmodel,,}${version}.db" ]]; then
                m2carddblist+=("${model}_${cardmodel,,}${version}.db")  # M.2 card's db file
            fi
            if [[ -f "${model}_${cardmodel,,}.db" ]]; then
                m2carddblist+=("${model}_${cardmodel,,}.db")            # M.2 card's db file
            fi
            m2cardlist+=("$cardmodel")                                  # M.2 card
        elif [[ $cardmodel =~ E[0-9][0-9]+M.+ ]]; then
            # Ethernet + M2 adaptor card
            if [[ -f "${model}_${cardmodel,,}${version}.db" ]]; then
                m2carddblist+=("${model}_${cardmodel,,}${version}.db")  # M.2 card's db file
            fi
            if [[ -f "${model}_${cardmodel,,}.db" ]]; then
                m2carddblist+=("${model}_${cardmodel,,}.db")            # M.2 card's db file
            fi
            m2cardlist+=("$cardmodel")                                  # M.2 card
        fi
    fi
}

m2_pool_support(){ 
    # M.2 drives in M2 adaptor card do not officially support storage pools
    if [[ -f /run/synostorage/disks/"$(basename -- "$1")"/m2_pool_support ]]; then  # GitHub issue #86, 87
        echo -n 1 > /run/synostorage/disks/"$(basename -- "$1")"/m2_pool_support
    fi
}

m2_drive(){ 
    # $1 is nvme1 etc
    # $2 is drive type (nvme or nvc)
    if [[ $m2 != "no" ]]; then
        # Check if is NVMe or SATA M.2 SSD
        if /usr/syno/bin/synodisk --enum -t cache | grep -q /dev/"$(basename -- "$1")"; then

            if [[ $2 == "nvme" || $2 == "nvc" ]]; then
                # Fix unknown vendor id if needed. GitHub issue #161
                # "Failed to get disk vendor" from synonvme --vendor-get
                # causes "Unsupported firmware version" warning.

                # Skip for models without nvme command
                if which synonvme >/dev/null; then
                    get_vid /dev/"$(basename -- "$1")"
                fi

                # Get M2 model and firmware version
                getm2info "$1" "$2"
            fi

            # Get M.2 card model if in M.2 card
            getcardmodel /dev/"$(basename -- "$1")"

            # Enable creating M.2 storage pool and volume in Storage Manager
            m2_pool_support "$1"

            rebootmsg=yes  # Show reboot message at end
        fi
    fi
}

is_ssd(){ 
    # $1 is sda, sata1 or nvme0
    # Show TRIM warning if SSD or NVMe in RAID 5 or 6
    if ! /usr/syno/bin/synodisk --isssd /dev/"$1" >/dev/null; then
        # exit code 0 = is not SSD
        # exit code 1 = is SSD

        # Ignore Synology SSDs/NVMe drives
        brand="$(cat /sys/block/"$1"/device/vendor)"

        if grep -q "$1" /proc/mdstat | grep -E 'raid5|raid6'; then
            if [[ $show_trim_warning != "yes" && $brand != "Synology" ]]; then
                show_trim_warning="yes" 
            fi
        fi
    fi
}

for d in /sys/block/*; do
    # $d is /sys/block/sata1 etc
    case "$(basename -- "${d}")" in
        sd*|hd*)
            if [[ $d =~ [hs]d[a-z][a-z]?$ ]]; then
                getdriveinfo "$d"
                is_ssd "$(basename -- "${d}")"
            fi
        ;;
        sas*)
            if [[ $d =~ sas[0-9][0-9]?[0-9]?$ ]]; then
                getdriveinfo "$d"
                is_ssd "$(basename -- "${d}")"
            fi
        ;;
        sata*)
            if [[ $d =~ sata[0-9][0-9]?[0-9]?$ ]]; then
                getdriveinfo "$d"
                is_ssd "$(basename -- "${d}")"

                # In case it's a SATA M.2 SSD in device tree model NAS
                # M.2 SATA drives in M2D18 or M2S17
                m2_drive "$d"
            fi
        ;;
        nvme*)
            if [[ $d =~ nvme[0-9][0-9]?n[0-9][0-9]?$ ]]; then
                m2_drive "$d" "nvme"
                #is_ssd "$(basename -- "${d}")"
            fi
        ;;
        nvc*)  # M.2 SATA drives (in PCIe M2D18 or M2S17 only?)
            if [[ $d =~ nvc[0-9][0-9]?$ ]]; then
                m2_drive "$d" "nvc"
                is_ssd "$(basename -- "${d}")"
            fi
        ;;
    esac
done


# Sort hdlist array into new hdds array to remove duplicates
if [[ ${#hdlist[@]} -gt "0" ]]; then
    while IFS= read -r -d '' x; do
        hdds+=("$x")
    done < <(printf "%s\0" "${hdlist[@]}" | sort -uz)        
fi

# Show hdds if hdds array isn't empty
if [[ ${#hdds[@]} -eq "0" ]]; then
    echo -e "No SATA or SAS drives found\n"
else
    echo -e "\nHDD/SSD models found: ${#hdds[@]}"
    num="0"
    while [[ $num -lt "${#hdds[@]}" ]]; do
        echo "${hdds[num]} GB"
        num=$((num +1))
    done
    echo
fi


# Sort nvmelist array into new nvmes array to remove duplicates
if [[ ${#nvmelist[@]} -gt "0" ]]; then
    while IFS= read -r -d '' x; do
        nvmes+=("$x")
    done < <(printf "%s\0" "${nvmelist[@]}" | sort -uz)        
fi

# Show nvmes if nvmes array isn't empty
if [[ $m2 != "no" ]]; then
    if [[ ${#nvmes[@]} -eq "0" ]]; then
        echo -e "No M.2 drives found\n"
    else    
        m2exists="yes"
        echo "M.2 drive models found: ${#nvmes[@]}"
        num="0"
        while [[ $num -lt "${#nvmes[@]}" ]]; do
            echo "${nvmes[num]} GB"
            num=$((num +1))
        done
        echo
    fi
fi


# Exit if no drives found
if [[ ${#hdds[@]} -eq "0" && ${#nvmes[@]} -eq "0" ]]; then
    ding
    echo -e "\n${Error}ERROR${Off} No drives found!" && exit 2
fi


# M.2 card db files
# Sort m2carddblist array into new m2carddbs array to remove duplicates
if [[ ${#m2carddblist[@]} -gt "0" ]]; then
    while IFS= read -r -d '' x; do
        m2carddbs+=("$x")
    done < <(printf "%s\0" "${m2carddblist[@]}" | sort -uz)        
fi

# M.2 cards
# Sort m2cardlist array into new m2cards array to remove duplicates
if [[ ${#m2cardlist[@]} -gt "0" ]]; then
    while IFS= read -r -d '' x; do
        m2cards+=("$x")
    done < <(printf "%s\0" "${m2cardlist[@]}" | sort -uz)        
fi

# Check m2cards array isn't empty
if [[ $m2 != "no" ]]; then
    if [[ ${#m2cards[@]} -eq "0" ]]; then
        echo -e "No M.2 PCIe cards found\n"
    else    
        echo "M.2 PCIe card models found: ${#m2cards[@]}"
        num="0"
        while [[ $num -lt "${#m2cards[@]}" ]]; do
            echo "${m2cards[num]}"
            num=$((num +1))
        done
        echo
    fi
fi


get_eunit_container_aliases(){ 
    # DSM can report one expansion unit with different model names.
    # For example, detection can return RX1217RP while the attached disks'
    # runtime container is RX1217-1 and DSM reads the rx1217 drive database.
    local ebox_info="$1"
    local runtime_root="${2:-/run/synostorage/disks}"
    local disk
    local container

    while IFS= read -r disk; do
        [[ -n $disk ]] || continue

        container=$(cat "$runtime_root/${disk##*/}/container" 2>/dev/null)
        container=$(printf "%s" "$container" | sed -E 's/-[0-9]+$//')

        if printf "%s\n" "$container" |
            grep -Eqi '^([FRD]XD?[0-9]{3,4})(rp|ii|sas)?$';
        then
            printf "%s\n" "$container"
        fi
    done < <(printf "%s\n" "$ebox_info" | awk '/Disk path:/ {print $NF}')
}


# Expansion units
ebox_conected=$(/usr/syno/bin/synodisk --enum -t ebox)
if [[ $ebox_conected ]]; then
    # Only device tree models have syno_slot_mapping
    # eSATA and InfiniBand ports both appear in syno_slot_mapping as:
    # Esata port count: 1
    # Eunit port 1 - RX1214
    if which syno_slot_mapping >/dev/null; then
        # syno_slot_mapping does not find SAS eunits
        eunitlist=($(/usr/syno/bin/syno_slot_mapping | grep 'Eunit port' | awk '{print $5}'))
    fi
    if [[ ${#eunitlist[@]} -eq "0" ]]; then
        # Create new /var/log/diskprediction log to ensure newly connected ebox is in latest log
        # Otherwise the new /var/log/diskprediction log is only created a midnight.
        /usr/syno/bin/syno_disk_data_collector record

        # Get list of connected expansion units (aka eunit/ebox)
        path="/var/log/diskprediction"
        # shellcheck disable=SC2012
        file=$(ls $path | tail -n1)
        eunitlist=($(grep -Eowi "([FRD]XD?[0-9]{3,4})(rp|ii|sas){0,2}" "$path/$file" | uniq))
    fi

    # Include the model name DSM uses for each expansion disk's runtime
    # container. The existing sort below removes duplicates.
    while IFS= read -r eunit_alias; do
        [[ -n $eunit_alias ]] && eunitlist+=("$eunit_alias")
    done < <(get_eunit_container_aliases "$ebox_conected")
fi

# Sort eunitlist array into new eunits array to remove duplicates
if [[ ${#eunitlist[@]} -gt "0" ]]; then
    while IFS= read -r -d '' x; do
        eunits+=("$x")
    done < <(printf "%s\0" "${eunitlist[@]}" | sort -uz)        
fi

# Check eunits array isn't empty
if [[ ${#eunits[@]} -eq "0" ]]; then
    echo -e "No Expansion Units found\n"
else    
    #eunitexists="yes"
    echo "Expansion Unit models found: ${#eunits[@]}"
    num="0"
    while [[ $num -lt "${#eunits[@]}" ]]; do
        echo "${eunits[num]}"
        num=$((num +1))
    done
    echo
fi


#------------------------------------------------------------------------------
# Check databases and add our drives if needed

# Host db files
if [[ -n "$model" ]]; then
    readarray -t db1list < <(find "$dbpath" -maxdepth 1 -name "${model}_host*.db" ! -name "rule_*" | sort)
    readarray -t db2list < <(find "$dbpath" -maxdepth 1 -name "${model}_host*.db.new" ! -name "rule_*" | sort)
else
    readarray -t db1list < <(find "$dbpath" -maxdepth 1 -name "*_host*.db" ! -name "rule_*" | sort)
    readarray -t db2list < <(find "$dbpath" -maxdepth 1 -name "*_host*.db.new" ! -name "rule_*" | sort)
fi

find_eunit_db_files(){ 
    # Match an exact expansion-unit model family while allowing Synology's
    # "_v7" and space-delimited filename suffixes. Do not let RX1217 also
    # select RX1217RP or RX1217SAS.
    local db_dir="$1"
    local extension="$2"
    local eunit
    shift 2

    for eunit in "$@"; do
        find "$db_dir" -maxdepth 1 -type f \
            \( -name "${eunit,,}${extension}" \
            -o -name "${eunit,,}_*${extension}" \
            -o -name "${eunit,,} *${extension}" \)
    done | sort -u
}


# Expansion Unit db files
readarray -t eunitdb1list < <(find_eunit_db_files "$dbpath" ".db" "${eunits[@]}")
readarray -t eunitdb2list < <(find_eunit_db_files "$dbpath" ".db.new" "${eunits[@]}")

# M.2 Card db files
for i in "${!m2cards[@]}"; do
    m2card_db1=$(find "$dbpath" -maxdepth 1 -name "${model}_${m2cards[i],,}*.db")
    m2card_db2=$(find "$dbpath" -maxdepth 1 -name "${model}_${m2cards[i],,}*.db.new")
    [[ -n "$m2card_db1" ]] && m2carddb1list+=("$m2card_db1")
    [[ -n "$m2card_db2" ]] && m2carddb2list+=("$m2card_db2")
done


if [[ ${#db1list[@]} -eq "0" ]]; then
    ding
    echo -e "${Error}ERROR 4${Off} Host db file not found!" && exit 4
fi
# Don't check .db.new as new installs don't have a .db.new file


getdbtype(){ 
    # Detect drive db type
    # Synology misspelt compatibility as compatbility
    if jq -e 'has("disk_compatbility_info")' "$1" >/dev/null 2>&1; then
        # DSM 7 drive db files have a top-level disk_compatbility_info key
        dbtype=7
    elif jq -e '.success == 1 and (.list | type == "array")' "$1" >/dev/null 2>&1; then
        # DSM 6 drive db files have success:1 and a list array
        dbtype=6
    elif [[ ! $1 =~ .*'.db.new' ]]; then
        # .db.new files are legitimately absent/empty on new installs, so only
        # warn for .db files
        if [[ ! -s "$1" ]]; then
            echo -e "${Error}ERROR${Off} $(basename -- "${1}") is 0 bytes!" >&2
        else
            echo -e "${Error}ERROR${Off} Unknown database type $(basename -- "${1}")!" >&2
        fi
        dbtype=1
    else
        dbtype=1
    fi
    #echo "db type: $dbtype" >&2  # debug
}


sanitize_smart_quotes(){ 
    # Fix manually edited db files edited in iOS or Word. Issue #591
    # Replace curly/smart quotes with straight ASCII quotes
    # Fixes db files that were hand-edited with an editor/app that
    # auto-converts straight quotes to curly quotes, breaking the JSON
    local file="$1"
    if grep -q $'\xe2\x80\x9c\|\xe2\x80\x9d' "$file" 2>/dev/null; then
        sed -i $'s/\xe2\x80\x9c/"/g; s/\xe2\x80\x9d/"/g' "$file"
        echo -e "Fixed smart quotes in ${Cyan}$(basename -- "$file")${Off}" >&2
    fi
}


db_is_unedited(){ 
    local ver t1 t2
    ver="${1%.new}"; ver="${ver%.db}.version"
    [[ -f $1 && -f $ver ]] || return 1
    t1=$(stat -c %Y "$1"); t2=$(stat -c %Y "$ver")
    (( t1 - t2 <= 2 && t2 - t1 <= 2 ))
}


backupdb(){ 
    # Backup database file if needed
    local fname
    [[ -z "$1" || ! -f "$1" ]] && return 1  # Don't try to backup non-existent files
    if [[ $2 == "long" ]]; then
        fname="$1"
    else
        fname=$(basename -- "${1}")
    fi

    # Fix smart quotes before backing up or using the file, so the
    # backup (and every later jq call) sees clean JSON
    if [[ "$1" =~ \.db$ || "$1" =~ \.db\.new$ ]]; then
        sanitize_smart_quotes "$1"
    fi

    if [[ "$1" =~ \.db$ ]]; then
        # No existing .bakdb backup of unedited db file
        if db_is_unedited "$1"; then
            if cp -p "$1" "$1.bakdb"; then
                echo -e "Backed up ${fname}" >&2
            else
                echo -e "${Error}ERROR 5${Off} Failed to backup ${fname}!" >&2
                return 1
            fi
        fi
    elif [[ "$1" =~ \.db\.new$ ]]; then
        :  # Replaced by syno_disk_db_update, no backup needed
    elif [[ ! -f "$1.bak" ]]; then
        # No existing backup of non-db files
        if [[ $(basename "$1") == "synoinfo.conf" ]]; then
            echo "" >&2  # Formatting for stdout
        fi
        if cp -p "$1" "$1.bak"; then
            echo -e "Backed up ${fname}" >&2
        else
            echo -e "${Error}ERROR 5${Off} Failed to backup ${fname}!" >&2
            return 1
        fi
    fi

    # Fix permissions if needed
    local octal
    octal=$(stat -c "%a %n" "$1" | cut -d" " -f1)
    if [[ ! $octal -eq 644 ]]; then
        chmod 644 "$1"
    fi
    return 0
}


compactdb(){ 
    # Compact database file if needed
    local lines
    lines=$(wc -l "$1" | cut -d" " -f1)
    if (grep -q ': ' "$1" && grep -q ', ' "$1") || [[ $lines -gt 1 ]]; then
        # DSM 7.3 and later or pretty-print style
        cp -p "$1" "$1.tmp" && jq -c . "$1.tmp" > "$1" && chmod 644 "$1" && rm "$1.tmp"

        # Check database is now compact
        lines=$(wc -l "$1" | cut -d" " -f1)
        if (grep -q ': ' "$1" && grep -q ', ' "$1") || [[ $lines -gt 1 ]]; then
            echo -e "${Error}ERROR${Off} Failed to compact ${1##*/}!" >&2
            return 1
        else
            return 0
        fi
    fi
}


# Python based function to remove duplicates using EOF method
check_and_merge_dupes(){ 
    local file="$1"
    local count
    local i
    local array

    [[ -z "$file" ]] && { echo "ERROR No file specified"; return 1; }

    # Detect duplicate 2nd-level keys (drive models) in json (db) file
    # jq removes the duplicates so we start with an array of drive models
    readarray -t array < <(jq . "$file" | grep -e '^    "' | cut -d'"' -f2)

    # Loop through array of drives in db file checking for duplicates
    for i in "${array[@]}"; do
        # Check if more than 1 of each drive in db file
        #count=$(grep -Eo "\"$i\"" "$file" | wc -l)
        count=$(grep -Foc "$i" "$file")
        if [[ $count -gt 1 ]]; then

            # Python 3 and 2.7 compatible HERE document
            python <<EOF
from __future__ import print_function
import json
import shutil
from collections import OrderedDict
import io
import sys

file_path = "$file"
backup_path = file_path + ".tmp"

# Create a backup first
shutil.copy(file_path, backup_path)

try:
    # io.open is compatible with both Python 2 and 3
    with io.open(file_path, "r", encoding="utf-8") as f:
        data = json.load(f)

    disk_info_items = list(data["disk_compatbility_info"].items())
    merged = OrderedDict()

    for k, v in disk_info_items:
        if k not in merged:
            merged[k] = v
        else:
            # merge nested dicts (firmware entries)
            merged[k].update(v)

    data["disk_compatbility_info"] = merged

    with io.open(file_path, "w", encoding="utf-8") as f:
        # json.dump(data, f, indent=2, ensure_ascii=False)
        json.dump(data, f, separators=(',', ':'), ensure_ascii=False)

except Exception as e:
    print("Error occurred: {}".format(e))
    # Restore backup on error
    shutil.copy(backup_path, file_path)
    raise
EOF

            if [[ $count -eq 2 ]]; then
                echo "Removed 1 duplicate drive from ${file##*/}"
            else
                echo "Removed $((count -1)) duplicate drives from ${file##*/}"
            fi
            
            chmod 644 "$file"
            break
        fi
    done
}


# Backup host database file if needed
for i in "${!db1list[@]}"; do
    backupdb "${db1list[i]}" ||{
        ding
        exit 5
        }
done
for i in "${!db2list[@]}"; do
    backupdb "${db2list[i]}" ||{
        ding
        exit 5  # maybe don't exit for .db.new file
        }
done


# Compact DSM 7.3.2 database files if needed
for i in "${!db1list[@]}"; do
    compactdb "${db1list[i]}" &&\
    check_and_merge_dupes "${db1list[i]}"
done
for i in "${!db2list[@]}"; do
    compactdb "${db2list[i]}" &&\
    check_and_merge_dupes "${db2list[i]}"
done


#------------------------------------------------------------------------------
# Edit db files

editcount(){ 
    # Count drives added to host db files
    if [[ $1 =~ .*\.db$ ]]; then
        db1Edits=$((db1Edits +1))
    elif [[ $1 =~ .*\.db.new ]]; then
        db2Edits=$((db2Edits +1))
    fi
}


editdb7(){ 
    # $1 is the db file
    local dbfile="$1" tmpfile existed

    tmpfile="$(mktemp "${dbfile}.XXXXXX")" || {
        echo -e "\n${Error}ERROR${Off} Failed to create tmp file for $(basename -- "$dbfile")"
        return 1
    }

    # Was the model already in the db? Determines "Added" vs "Updated" wording
    # and whether we also need to write the "default" block.
    if jq -c -e --arg model "$hdmodel" '.disk_compatbility_info[$model]' "$dbfile" >/dev/null; then
        existed=yes
    fi

    if jq -c --arg model "$hdmodel" --arg fw "$fwrev" --argjson fwbn 1 --argjson size_gb "$size_gb" '
        def interval:
            {
                compatibility: "support",
                not_yet_rolling_status: "support",
                fw_dsm_update_status_notify: false,
                barebone_installable: true,
                barebone_installable_v2: "auto",
                smart_test_ignore: false,
                smart_attr_ignore: false
            };
        if (.disk_compatbility_info[$model] == null) then
            .disk_compatbility_info[$model] = {
                ($fw): { fw_buildnumber: $fwbn, compatibility_interval: [interval] },
                default: { size_gb: $size_gb, compatibility_interval: [interval] }
            }
        else
            .disk_compatbility_info[$model][$fw] = { fw_buildnumber: $fwbn, compatibility_interval: [interval] }
        end
    ' "$dbfile" > "$tmpfile"; then

        if jq -c -e --arg hdmodel "$hdmodel" --arg fwrev "$fwrev" \
            '.disk_compatbility_info[$hdmodel] | has($fwrev)' "$tmpfile" > /dev/null; then
            if mv "$tmpfile" "$dbfile"; then
                chmod 644 "$dbfile"
                if [[ $existed == "yes" ]]; then
                    echo -e "Updated ${Yellow}$hdmodel ($fwrev)${Off} in ${Cyan}$(basename -- "$dbfile")${Off}"
                else
                    echo -e "Added ${Yellow}$hdmodel ($fwrev)${Off} to ${Cyan}$(basename -- "$dbfile")${Off}"
                    editcount "$dbfile"
                fi
            else
                echo -e "\n${Error}ERROR${Off} Failed to save $(basename -- "$dbfile")"
                rm -f "$tmpfile"
            fi
        else
            echo -e "\n${Error}ERROR${Off} Failed to add $hdmodel ($fwrev) to $(basename -- "$dbfile")"
            rm -f "$tmpfile"
        fi
    else
        echo -e "\n${Error}ERROR${Off} jq failed editing $(basename -- "$dbfile")"
        rm -f "$tmpfile"
    fi
}


updatedb(){ 
    hdmodel=$(printf "%s" "$1" | cut -d"," -f 1)
    fwrev=$(printf "%s" "$1" | cut -d"," -f 2)
    size_gb=$(printf "%s" "$1" | cut -d"," -f 3)

    # Check if db file is new or old style
    getdbtype "$2"

    if [[ $dbtype -gt "6" ]]; then
        # db type 7 used from DSM 7.1 and later
        if jq -c -e --arg hdmodel "$hdmodel" --arg fwrev "$fwrev" \
            '.disk_compatbility_info[$hdmodel] | has($fwrev)' "$2" > /dev/null; then

            # Entry exists. Check it has fw_buildnumber (added by the #585 fix).
            # Entries written by older script versions may be missing it, which
            # stops synostgdisk generating compatibility_action for that disk. Issue #598
            if jq -c -e --arg hdmodel "$hdmodel" --arg fwrev "$fwrev" \
                '.disk_compatbility_info[$hdmodel][$fwrev] | has("fw_buildnumber") | not' \
                "$2" > /dev/null; then
                backfill_fw_buildnumber "$hdmodel" "$fwrev" "$2"
            else
                echo -e "${Yellow}$hdmodel ($fwrev)${Off} already exists in ${Cyan}$(basename -- "$2")${Off}" >&2
            fi
        else
            editdb7 "$2"
        fi

        # Edit existing drives in db with compatibility:unverified  # Issue #224
        if grep -q 'unverified' "$2"; then
            sed -i 's/unverified/support/g' "$2"
            if ! grep -q 'unverified' "$2"; then
                echo -e "Edited unverified drives in ${Cyan}$(basename -- "$2")${Off}" >&2
            fi
        fi

        # Edit existing drives in db with compatibility:not_support
        if [[ $incompatible == "yes" ]]; then
            if grep -q 'not_support' "$2"; then
                sed -i 's/not_support/support/g' "$2"
                if ! grep -q 'not_support' "$2"; then
                    echo -e "Edited incompatible drives in ${Cyan}$(basename -- "$2")${Off}" >&2
                fi
            fi
        fi
    elif [[ $dbtype -eq "6" ]]; then
        # db type 6 used up to DSM 7.0.1
        local hdmodel_sed
        hdmodel_sed="${hdmodel//\"/\\\"}"   # escape " for sed/JSON
        hdmodel_sed="${hdmodel_sed//\//\\/}"  # escape / for sed

        if grep -q "$hdmodel" "$2"; then
            echo -e "${Yellow}$hdmodel${Off} already exists in ${Cyan}$(basename -- "$2")${Off}" >&2
        else
            # example:
            # {"model":"WD60EFRX-68MYMN1","firmware":"82.00A82","rec_intvl":[1]},
            # Don't need to add firmware version?
            #string="{\"model\":\"${hdmodel}\",\"firmware\":\"${fwrev}\",\"rec_intvl\":\[1\]},"
            #string="{\"model\":\"${hdmodel}\",\"firmware\":\"\",\"rec_intvl\":\[1\]},"
            string="{\"model\":\"${hdmodel_sed}\",\"firmware\":\"\",\"rec_intvl\":\[1\]},"
            # {"success":1,"list":[
            startstring="{\"success\":1,\"list\":\["
            # example:
            # {"success":1,"list":[{"model":"WD60EFRX-68MYMN1","firmware":"82.00A82","rec_intvl":[1]},
            #if sed -i "s/$startstring/$startstring$string/" "$2"; then
            #if sed -i "s/${startstring//\//\\/}/${startstring//\//\\/}$string/" "$2"; then
            if sed -i "s/$startstring/$startstring${string//\//\\/}/" "$2"; then
                echo -e "Added ${Yellow}$hdmodel$ ($fwrev)${Off} to ${Cyan}$(basename -- "$2")${Off}"
            else
                ding
                echo -e "\n${Error}ERROR 8${Off} Failed to update $(basename -- "$2")${Off}" >&2
                exit 8
            fi
        fi
    fi
}


backfill_fw_buildnumber(){ 
    # $1 hdmodel, $2 fwrev, $3 db file
    local dbfile="$3" tmpfile
    tmpfile="$(mktemp "${dbfile}.XXXXXX")" || {
        echo -e "\n${Error}ERROR${Off} Failed to create tmp file for $(basename -- "$dbfile")"
        return 1
    }
    if jq -c --arg model "$1" --arg fw "$2" --argjson fwbn 1 \
        '.disk_compatbility_info[$model][$fw].fw_buildnumber = $fwbn' \
        "$dbfile" > "$tmpfile" && mv "$tmpfile" "$dbfile"; then
        chmod 644 "$dbfile"
        echo -e "Updated ${Yellow}$1 ($2)${Off} in ${Cyan}$(basename -- "$dbfile")${Off} (added missing fw_buildnumber)"
    else
        echo -e "\n${Error}ERROR${Off} Failed to backfill fw_buildnumber for $1 ($2) in $(basename -- "$dbfile")"
        rm -f "$tmpfile"
    fi
}


# Fix "size_gb": 6001, for 6 TB drives caused by v3.5.104 to v3.6.126
if [[ "${#db1list[@]}" -gt "0" ]]; then
    for i in "${!db1list[@]}"; do
        sed -i 's/"size_gb": 6001/"size_gb": 6000/g' "${db1list[i]}"
        sed -i 's/"size_gb":6001/"size_gb":6000/g' "${db1list[i]}"
    done
fi
if [[ "${#db2list[@]}" -gt "0" ]]; then
    for i in "${!db2list[@]}"; do
        sed -i 's/"size_gb": 6001/"size_gb": 6000/g' "${db2list[i]}"
        sed -i 's/"size_gb":6001/"size_gb":6000/g' "${db2list[i]}"
    done
fi

# Fix ,, instead of , bug caused by v3.3.75
if [[ "${#db1list[@]}" -gt "0" ]]; then
    for i in "${!db1list[@]}"; do
        sed -i "s/,,/,/" "${db1list[i]}"
    done
fi
if [[ "${#db2list[@]}" -gt "0" ]]; then
    for i in "${!db2list[@]}"; do
        sed -i "s/,,/,/" "${db2list[i]}"
    done
fi

# HDDs and SATA SSDs
num="0"
while [[ $num -lt "${#hdds[@]}" ]]; do
    for i in "${!db1list[@]}"; do
        updatedb "${hdds[$num]}" "${db1list[i]}"
    done
    for i in "${!db2list[@]}"; do
        updatedb "${hdds[$num]}" "${db2list[i]}"
    done

    #------------------------------------------------
    # Expansion Units
    for i in "${!eunitdb1list[@]}"; do
        backupdb "${eunitdb1list[i]}" &&\
            compactdb "${eunitdb1list[i]}" &&\
            check_and_merge_dupes "${eunitdb1list[i]}" &&\
            updatedb "${hdds[$num]}" "${eunitdb1list[i]}"
    done
    for i in "${!eunitdb2list[@]}"; do
        backupdb "${eunitdb2list[i]}" &&\
            compactdb "${eunitdb2list[i]}" &&\
            check_and_merge_dupes "${eunitdb2list[i]}" &&\
            updatedb "${hdds[$num]}" "${eunitdb2list[i]}"
    done
    #------------------------------------------------

    num=$((num +1))
done

# M.2 NVMe/SATA drives
num="0"
while [[ $num -lt "${#nvmes[@]}" ]]; do
    for i in "${!db1list[@]}"; do
        updatedb "${nvmes[$num]}" "${db1list[i]}"
    done
    for i in "${!db2list[@]}"; do
        updatedb "${nvmes[$num]}" "${db2list[i]}"
    done

    #------------------------------------------------
    # M.2 adaptor cards
    for i in "${!m2carddb1list[@]}"; do
        backupdb "${m2carddb1list[i]}" &&\
            compactdb "${m2carddb1list[i]}" &&\
            check_and_merge_dupes "${m2carddb1list[i]}" &&\
            updatedb "${nvmes[$num]}" "${m2carddb1list[i]}"
    done
    for i in "${!m2carddb2list[@]}"; do
        backupdb "${m2carddb2list[i]}" &&\
            compactdb "${m2carddb2list[i]}" &&\
            check_and_merge_dupes "${m2carddb2list[i]}" &&\
            updatedb "${nvmes[$num]}" "${m2carddb2list[i]}"
    done
    #------------------------------------------------

    num=$((num +1))
done


#------------------------------------------------------------------------------
# Enable unsupported Synology M2 PCIe cards

enable_card(){ 
    # $1 is the file
    # $2 is the section
    # $3 is the card model and mode
    if [[ -f $1 && -n $2 && -n $3 ]]; then
        backupdb "$adapter_cards" long
        backupdb "$adapter_cards2" long

        # Check if section exists
        if ! grep -q '^\['"$2"'\]$' "$1"; then
            echo -e "Section [$2] not found in $(basename -- "$1")!" >&2
            return
        fi
        # Check if already enabled
        #
        # No idea if "cat /proc/sys/kernel/syno_hw_version" returns upper or lower case RP
        # "/usr/syno/etc.defaults/adapter_cards.conf" uses lower case rp but upper case RS
        # So we'll convert RP to rp when needed.
        #
        modelrplowercase=${modelname//RP/rp}
        val=$(/usr/syno/bin/get_section_key_value "$1" "$2" "$modelrplowercase")
        if [[ $val != "yes" ]]; then
            # /usr/syno/etc.defaults/adapter_cards.conf
            if /usr/syno/bin/set_section_key_value "$1" "$2" "$modelrplowercase" yes; then
                # /usr/syno/etc/adapter_cards.conf
                /usr/syno/bin/set_section_key_value "$adapter_cards2" "$2" "$modelrplowercase" yes
                echo -e "Enabled ${Yellow}$3${Off} for ${Cyan}$modelname${Off}" >&2
                rebootmsg=yes  # Show reboot message at end
                reboot_needed="yes"  # Reboot once if --reboot option used and DSM build has updated
            else
                echo -e "${Error}ERROR 9${Off} Failed to enable $3 for ${modelname}!" >&2
            fi
        else
            echo -e "${Yellow}$3${Off} already enabled for ${Cyan}$modelname${Off}" >&2
        fi
    fi
}

dts_m2_card(){ 
# $1 is the card model
# $2 is the dts file

# Remove last }; so we can append to dts file
sed -i '/^};/d' "$2"

# Append PCIe M.2 card node to dts file
if [[ $1 == E10M20-T1 || $1 == M2D20 ]]; then
    cat >> "$2" <<EOM2D

	$1 {
		compatible = "Synology";
		model = "synology_${1,,}";
		power_limit = "14.85,14.85";

		m2_card@1 {

			nvme {
				pcie_postfix = "00.0,08.0,00.0";
				port_type = "ssdcache";
			};
		};

		m2_card@2 {

			nvme {
				pcie_postfix = "00.0,04.0,00.0";
				port_type = "ssdcache";
			};
		};
	};
};
EOM2D

elif [[ $1 == M2D18 ]]; then
    cat >> "$2" <<EOM2D18

	M2D18 {
		compatible = "Synology";
		model = "synology_m2d18";
		power_limit = "9.9,9.9";

		m2_card@1 {

			ahci {
				pcie_postfix = "00.0,03.0,00.0";
				ata_port = <0x00>;
			};

			nvme {
				pcie_postfix = "00.0,04.0,00.0";
				port_type = "ssdcache";
			};
		};

		m2_card@2 {

			ahci {
				pcie_postfix = "00.0,03.0,00.0";
				ata_port = <0x01>;
			};

			nvme {
				pcie_postfix = "00.0,05.0,00.0";
				port_type = "ssdcache";
			};
		};
	};
};
EOM2D18

elif [[ $1 == M2D17 ]]; then
    cat >> "$2" <<EOM2D17

	M2D17 {
		compatible = "Synology";
		model = "synology_m2d17";
		power_limit = "9.9,9.9";

		m2_card@1 {

			ahci {
				pcie_postfix = "00.0,03.0,00.0";
				ata_port = <0x00>;
			};
		};

		m2_card@2 {

			ahci {
				pcie_postfix = "00.0,03.0,00.0";
				ata_port = <0x01>;
			};
		};
	};
};
EOM2D17

fi
}

is_schedule_running(){ 
    # $1 is script's filename. e.g. syno_hdd_db.sh etc
    local file="/usr/syno/etc/esynoscheduler/esynoscheduler.db"
    local rows offset task status pid result

    # Get number of rows in database
    rows=$(sqlite3 "${file}" <<ECNT
SELECT COUNT(*) from task;
.quit
ECNT
)
    # Check if script is running from task scheduler
    offset="0"
    while [[ $rows != "$offset" ]]; do
        task=$(sqlite3 "$file" "SELECT operation FROM task WHERE rowid = (SELECT rowid FROM task LIMIT 1 OFFSET ${offset});")
        if echo "$task" | grep -q "$1"; then
            status=$(sqlite3 "$file" "SELECT status FROM task WHERE rowid = (SELECT rowid FROM task LIMIT 1 OFFSET ${offset});")
            pid=$(echo "$status" | cut -d"[" -f2 | cut -d"]" -f1)
            if [[ $pid -gt "0" ]]; then
                result=$((result +pid))
            fi
        fi
        offset=$((offset +1))
    done
    [ -n "$result" ] || return 1
}

install_binfile(){ 
    # install_binfile <file> <file-url> <destination> <chmod> <bundled-path> <hash>
    # example:
    #  file_url="https://raw.githubusercontent.com/${repo}/main/bin/dtc"
    #  install_binfile dtc "$file_url" /usr/bin/dtc a+x bin/dtc

    if [[ -f "${scriptpath}/$5" ]]; then
        binfile="${scriptpath}/$5"
        echo -e "\nInstalling ${1}"
    elif [[ -f "${scriptpath}/$(basename -- "$5")" ]]; then
        binfile="${scriptpath}/$(basename -- "$5")"
        echo -e "\nInstalling ${1}"
    else
        # Download binfile
        if [[ $autoupdate == "yes" ]]; then
            reply=y
        elif is_schedule_running "$(basename -- "$0")"; then
            reply=y
        else
            echo -e "\nNeed to download ${1}"
            echo -e "${Cyan}Do you want to download ${1}?${Off} [y/n]"
            read -r -t 30 reply
        fi
        if [[ ${reply,,} == "y" ]]; then
            echo -e "\nDownloading ${1}"
            if ! curl -kL -m 30 --connect-timeout 5 "$2" -o "/tmp/$1"; then
                echo -e "${Error}ERROR${Off} Failed to download ${1}!"
                return
            fi
            binfile="/tmp/${1}"

            printf "Downloaded md5: "
            md5sum -b "$binfile" | awk '{print $1}'

            md5=$(md5sum -b "$binfile" | awk '{print $1}')
            if [[ $md5 != "$6" ]]; then
                echo "Expected md5:   $6"
                echo -e "${Error}ERROR${Off} Downloaded $1 md5 hash does not match!"
                exit 1
            fi
        else
            echo -e "${Error}ERROR${Off} Cannot add M2 PCIe card without ${1}!"
            exit 1
        fi
    fi

    # Set binfile executable
    chmod "$4" "$binfile"

    # Copy binfile to destination
    cp -p "$binfile" "$3"
}

edit_modeldtb(){ 
    # $1 is E10M20-T1 or M2D20 or M2D18 or M2D17
    if [[ -f /etc.defaults/model.dtb ]]; then  # Is device tree model
        # Check if dtc exists and is executable
        if [[ ! -x $(which dtc) ]]; then
            md5hash="01381dabbe86e13a2f4a8017b5552918"
            branch="main"
            file_url="https://raw.githubusercontent.com/${repo}/${branch}/bin/dtc"
            # install_binfile <file> <file-url> <destination> <chmod> <bundled-path> <hash>
            install_binfile dtc "$file_url" /usr/sbin/dtc "a+x" bin/dtc "$md5hash"
        fi

        # Check again if dtc exists and is executable
        if [[ -x /usr/sbin/dtc ]]; then

            # Backup model.dtb
            backupdb "$dtb_file" long

            # Output model.dtb to model.dts
            dtc -q -I dtb -O dts -o "$dts_file" "$dtb_file"  # -q Suppress warnings
            chmod 644 "$dts_file"

            # Edit model.dts
            for c in "${cards[@]}"; do
                # Edit model.dts if needed
                if ! grep -q "$c" "$dtb_file"; then
                    dts_m2_card "$c" "$dts_file"
                    echo -e "Added ${Yellow}$c${Off} to ${Cyan}model${hwrev}.dtb${Off}" >&2

                    # Compile model.dts to model.dtb
                    if dtc -q -I dts -O dtb -o "$dtb_file" "$dts_file"; then  # -q Suppress warnings
                        # Set owner and permissions for model.dtb
                        chmod a+r "$dtb_file"
                        chown root:root "$dtb_file"
                        cp -pu "$dtb_file" "$dtb2_file"  # Copy dtb file to /etc

                        rebootmsg=yes  # Show reboot message at end
                        reboot_needed="yes"  # Reboot once if --reboot option used and DSM build has updated
                    else
                        echo -e "${Error}ERROR${Off} Failed to compile model.dtb!" >&2
                        # Restore /etc.defaults/model.dtb from backup
                        [[ -f ${dtb_file}.bak ]] && cp -p "${dtb_file}.bak" "$dtb_file"
                    fi
                else
                    echo -e "${Yellow}$c${Off} already exists in ${Cyan}model${hwrev}.dtb${Off}" >&2
                fi
            done
        else
            echo -e "${Error}ERROR${Off} Missing /usr/sbin/dtc or not executable!" >&2
        fi
    fi
}


for c in "${m2cards[@]}"; do
    case "$c" in
        E10M20-T1)
            echo ""
            enable_card "$adapter_cards" E10M20-T1_sup_nic "E10M20-T1 NIC"
            enable_card "$adapter_cards" E10M20-T1_sup_nvme "E10M20-T1 NVMe"
            #enable_card "$adapter_cards" E10M20-T1_sup_sata "E10M20-T1 SATA"
            cards=(E10M20-T1) && edit_modeldtb
        ;;
        M2D20)
            echo ""
            enable_card "$adapter_cards" M2D20_sup_nvme "M2D20 NVMe"
            cards=(M2D20) && edit_modeldtb
        ;;
        M2D18)
            echo ""
            enable_card "$adapter_cards" M2D18_sup_nvme "M2D18 NVMe"
            enable_card "$adapter_cards" M2D18_sup_sata "M2D18 SATA"
            cards=(M2D18) && edit_modeldtb
        ;;
        M2D17)
            echo ""
            enable_card "$adapter_cards" M2D17_sup_sata "M2D17 SATA"
            cards=(M2D17) && edit_modeldtb
        ;;
        *)
            echo "Unknown M2 card type: $c"
        ;;
    esac
done


#------------------------------------------------------------------------------
# Set or restore writemostly

if [[ $ssd == "yes" ]]; then
    # Get array of internal drives
    readarray -t internal_drives < <(/usr/syno/bin/synodisk --enum -t internal | grep 'Disk path' | cut -d"/" -f3)

    if [[ $ssd_restore == "yes" ]]; then
        # Restore all internal drives to just in_sync
        echo -e "\nRestoring internal drive's state"
        for idrive in "${internal_drives[@]}"; do
            #if ! grep -q "write_mostly"; then 
                set_writemostly -writemostly "$idrive"
            #fi
        done

    elif [[ ${#ssds_writemostly[@]} -gt "0" ]]; then
        # User specified their fast drive(s)
        echo -e "\nSetting slow internal HDDs state to write_mostly"
        if [[ ${ssds_writemostly[*]} =~ "nvme" ]]; then
            echo "NVMe drives don't have DSM system or swap partitions"
        else
            for idrive in "${internal_drives[@]}"; do
                if [[ ! ${ssds_writemostly[*]} =~ $idrive ]]; then
                    set_writemostly writemostly "$idrive"
                fi
            done
        fi

    else
        # Get list of internal HDDs and qty of SSDs
        internal_ssd_qty="0"
        for idrive in "${internal_drives[@]}"; do
            if /usr/syno/bin/synodisk --isssd /dev/"${idrive:?}" >/dev/null; then
                # exit code 0 = is not SSD
                # exit code 1 = is SSD

                # Add internal HDDs to array
                internal_hdds+=("$idrive")
            else
                # Count number of internal 2.5 inch SSDs
                internal_ssd_qty=$((internal_ssd_qty +1))
            fi
        done

        # Set HDDs to writemostly if there's also internal SSDs
        if [[ $internal_ssd_qty -gt "0" && ${#internal_hdds[@]} -gt "0" ]]; then
            # There are internal SSDs and HDDs
            echo -e "\nSetting internal HDDs state to write_mostly"
            for idrive in "${internal_hdds[@]}"; do
                set_writemostly writemostly "$idrive"
            done
        else
            echo -e "\nNo internal 2.5 inch SSDs found so not setting write mostly on the HDDs"
        fi
    fi
fi


#------------------------------------------------------------------------------
# Edit /etc.defaults/synoinfo.conf

# Backup synoinfo.conf if needed
backupdb "$synoinfo" ||{
    ding
    exit 9
}

# Optionally disable "support_disk_compatibility"
sdc=support_disk_compatibility
setting="$(/usr/syno/bin/synogetkeyvalue $synoinfo $sdc)"
if [[ $force == "yes" ]]; then
    if [[ $setting == "yes" ]]; then
        # Disable support_disk_compatibility
        /usr/syno/bin/synosetkeyvalue "$synoinfo" "$sdc" "no"
        setting="$(/usr/syno/bin/synogetkeyvalue "$synoinfo" $sdc)"
        if [[ $setting == "no" ]]; then
            echo -e "\nDisabled support disk compatibility."
        fi
    elif [[ $setting == "no" ]]; then
        echo -e "\nSupport disk compatibility already disabled."
    fi
else
    if [[ $setting == "no" ]]; then
        # Enable support_disk_compatibility
        /usr/syno/bin/synosetkeyvalue "$synoinfo" "$sdc" "yes"
        setting="$(/usr/syno/bin/synogetkeyvalue "$synoinfo" $sdc)"
        if [[ $setting == "yes" ]]; then
            echo -e "\nRe-enabled support disk compatibility."
        fi
        sdc_reenabled=yes
    elif [[ $setting == "yes" ]]; then
        echo -e "\nSupport disk compatibility already enabled."
    fi
fi


# Optionally disable memory compatibility warnings
smc=support_memory_compatibility
setting="$(/usr/syno/bin/synogetkeyvalue $synoinfo $smc)"
settingbak="$(/usr/syno/bin/synogetkeyvalue $synoinfo.bak $smc)"

if [[ -z $settingbak || -z $setting ]]; then
    # For older models that don't use "support_memory_compatibility"
    memcheck="/usr/lib/systemd/system/SynoMemCheck.service"
    memcheck_value="$(/usr/syno/bin/synogetkeyvalue "$memcheck" ExecStart)"
    if [[ $ram == "yes" ]]; then
        if [[ $memcheck_value == "/usr/syno/bin/syno_mem_check" ]]; then
            # Disable SynoMemCheck.service
            /usr/syno/bin/synosetkeyvalue "$memcheck" ExecStart /bin/true
            memcheck_value="$(/usr/syno/bin/synogetkeyvalue "$memcheck" ExecStart)"
            if [[ $memcheck_value == "/bin/true" ]]; then
                echo -e "\nDisabled SynoMemCheck memory compatibility."
            fi
        elif [[ $memcheck_value == "/bin/true" ]]; then
            echo -e "\nSynoMemCheck memory compatibility already disabled."
        fi
    else
        if [[ $memcheck_value == "/bin/true" ]]; then
            # Enable SynoMemCheck.service
            /usr/syno/bin/synosetkeyvalue "$memcheck" ExecStart /usr/syno/bin/syno_mem_check
            memcheck_value="$(/usr/syno/bin/synogetkeyvalue "$memcheck" ExecStart)"
            if [[ $memcheck_value == "/usr/syno/bin/syno_mem_check" ]]; then
                echo -e "\nRe-enabled SynoMemCheck memory compatibility."
            fi
        elif [[ $memcheck_value == "/usr/syno/bin/syno_mem_check" ]]; then
            echo -e "\nSynoMemCheck memory compatibility already enabled."
        fi
    fi
else
    # Disable "support_memory_compatibility" (not for older models)
    if [[ $ram == "yes" ]]; then
        if [[ $setting == "yes" ]]; then
            # Disable support_memory_compatibility
            /usr/syno/bin/synosetkeyvalue "$synoinfo" "$smc" "no"
            setting="$(/usr/syno/bin/synogetkeyvalue "$synoinfo" $smc)"
            if [[ $setting == "no" ]]; then
                echo -e "\nDisabled support memory compatibility."
            fi
        elif [[ $setting == "no" ]]; then
            echo -e "\nSupport memory compatibility already disabled."
        fi
    else
        if [[ $setting == "no" ]]; then
            # Enable support_memory_compatibility
            /usr/syno/bin/synosetkeyvalue "$synoinfo" "$smc" "yes"
            setting="$(/usr/syno/bin/synogetkeyvalue "$synoinfo" $smc)"
            if [[ $setting == "yes" ]]; then
                echo -e "\nRe-enabled support memory compatibility."
            fi
        elif [[ $setting == "yes" ]]; then
            echo -e "\nSupport memory compatibility already enabled."
        fi
    fi
fi

# Optionally set mem_max_mb to the amount of installed memory
if [[ $dsm -gt "6" ]]; then  # DSM 6 as has no dmidecode
    if [[ $ram == "yes" && -f /usr/sbin/dmidecode ]]; then
        # Get total amount of installed memory
        #IFS=$'\n' read -r -d '' -a array < <(dmidecode -t memory | grep "[Ss]ize")  # GitHub issue #86, 87
        IFS=$'\n' read -r -d '' -a array < <(dmidecode -t memory |\
            grep -E "[Ss]ize: [0-9]+ [MG]{1}[B]{1}$")  # GitHub issue #86, 87, 106
        if [[ ${#array[@]} -gt "0" ]]; then
            num="0"
            while [[ $num -lt "${#array[@]}" ]]; do
                check=$(printf %s "${array[num]}" | awk '{print $1}')
                if [[ ${check,,} == "size:" ]]; then
                    ramsize=$(printf %s "${array[num]}" | awk '{print $2}')           # GitHub issue #86, 87
                    bytes=$(printf %s "${array[num]}" | awk '{print $3}')             # GitHub issue #86, 87
                    if [[ $ramsize =~ ^[0-9]+$ ]]; then  # Check $ramsize is numeric  # GitHub issue #86, 87
                        if [[ $bytes == "GB" ]]; then    # DSM 7.2 dmidecode returned GB
                            ramsize=$((ramsize * 1024))  # Convert to MB              # GitHub issue #107
                        fi
                        if [[ $ramtotal ]]; then
                            ramtotal=$((ramtotal +ramsize))
                        else
                            ramtotal="$ramsize"
                        fi
                    fi
                fi
                num=$((num +1))
            done
        fi
        # Set mem_max_mb to the amount of installed memory
        setting="$(/usr/syno/bin/synogetkeyvalue $synoinfo mem_max_mb)"
        settingbak="$(/usr/syno/bin/synogetkeyvalue ${synoinfo}.bak mem_max_mb)"      # GitHub issue #107
        if [[ $ramtotal =~ ^[0-9]+$ ]]; then   # Check $ramtotal is numeric
            if [[ $ramtotal -gt "$setting" ]]; then
                /usr/syno/bin/synosetkeyvalue "$synoinfo" mem_max_mb "$ramtotal"
                # Check we changed mem_max_mb
                setting="$(/usr/syno/bin/synogetkeyvalue $synoinfo mem_max_mb)"
                if [[ $ramtotal == "$setting" ]]; then
                    #echo -e "\nSet max memory to $ramtotal MB."
                    ramgb=$((ramtotal / 1024))
                    echo -e "\nSet max memory to $ramgb GB."
                else
                    echo -e "\n${Error}ERROR${Off} Failed to change max memory!"
                fi

            elif [[ $setting -gt "$ramtotal" && $setting -gt "$settingbak" ]];  # GitHub issue #107 
            then
                # Fix setting is greater than both ramtotal and default in syninfo.conf.bak
                /usr/syno/bin/synosetkeyvalue "$synoinfo" mem_max_mb "$settingbak"
                # Check we restored mem_max_mb
                setting="$(/usr/syno/bin/synogetkeyvalue $synoinfo mem_max_mb)"
                if [[ $settingbak == "$setting" ]]; then
                    #echo -e "\nSet max memory to $ramtotal MB."
                    ramgb=$((ramtotal / 1024))
                    echo -e "\nRestored max memory to $ramgb GB."
                else
                    echo -e "\n${Error}ERROR${Off} Failed to restore max memory!"
                fi

            elif [[ $ramtotal == "$setting" ]]; then
                #echo -e "\nMax memory already set to $ramtotal MB."
                ramgb=$((ramtotal / 1024))
                echo -e "\nMax memory already set to $ramgb GB."
            else [[ $ramtotal -lt "$setting" ]]
                #echo -e "\nMax memory is set to $setting MB."
                ramgb=$((setting / 1024))
                echo -e "\nMax memory is set to $ramgb GB."
            fi
        else
            echo -e "\n${Error}ERROR${Off} Total memory size is not numeric: '$ramtotal'"
        fi
    fi
fi


# Enable nvme support
# shellcheck disable=SC2010  # Don't warn about "Don't use ls | grep"
#if ls /dev | grep -q nvme; then  # Causes "ls: write error: Broken pipe" in DSM 7.4.1 Update 2.
if ls /dev | grep nvme >/dev/null; then
    if [[ $m2 != "no" ]]; then
        # Check if nvme support is enabled
        setting="$(/usr/syno/bin/synogetkeyvalue $synoinfo supportnvme)"
        enabled=""
        if [[ ! $setting ]]; then
            # Add supportnvme="yes"
            /usr/syno/bin/synosetkeyvalue "$synoinfo" supportnvme "yes"
            enabled="yes"
        elif [[ $setting == "no" ]]; then
            # Change supportnvme="no" to "yes"
            /usr/syno/bin/synosetkeyvalue "$synoinfo" supportnvme "yes"
            enabled="yes"
        elif [[ $setting == "yes" ]]; then
            echo -e "\nNVMe support already enabled."
        fi

        # Check if we enabled nvme support
        setting="$(/usr/syno/bin/synogetkeyvalue $synoinfo supportnvme)"
        if [[ $enabled == "yes" ]]; then
            if [[ $setting == "yes" ]]; then
                echo -e "\nEnabled NVMe support."
            else
                echo -e "\n${Error}ERROR${Off} Failed to enable NVMe support!"
            fi
        fi
    fi
fi


# Enable m2 volume support
# shellcheck disable=SC2010  # Don't warn about "Don't use ls | grep"
#if ls /dev | grep -q "nv[cm]"; then  # Causes "ls: write error: Broken pipe" in DSM 7.4.1 Update 2.
if ls /dev | grep "nv[cm]" >/dev/null; then  
    if [[ $m2 != "no" ]]; then
        if [[ $m2exists == "yes" ]]; then
            # Check if m2 volume support is enabled
            smp=support_m2_pool
            setting="$(/usr/syno/bin/synogetkeyvalue $synoinfo ${smp})"
            enabled=""
            if [[ ! $setting ]]; then
                # Add support_m2_pool="yes"
                #echo 'support_m2_pool="yes"' >> "$synoinfo"
                /usr/syno/bin/synosetkeyvalue "$synoinfo" "$smp" "yes"
                enabled="yes"
            elif [[ $setting == "no" ]]; then
                # Change support_m2_pool="no" to "yes"
                /usr/syno/bin/synosetkeyvalue "$synoinfo" "$smp" "yes"
                enabled="yes"
            elif [[ $setting == "yes" ]]; then
                #echo -e "\nM.2 volume support already enabled."
                echo -e "\nM.2 volume support already enabled in $synoinfo"
            fi

            # Check if m2 volume support is enabled in /etc/synoinfo.conf
            smp=support_m2_pool
            setting="$(/usr/syno/bin/synogetkeyvalue $synoinfo2 ${smp})"
            enabled2=""
            if [[ ! $setting ]]; then
                # Add support_m2_pool="yes"
                #echo 'support_m2_pool="yes"' >> "$synoinfo2"
                /usr/syno/bin/synosetkeyvalue "$synoinfo2" "$smp" "yes"
                enabled2="yes"
            elif [[ $setting == "no" ]]; then
                # Change support_m2_pool="no" to "yes"
                /usr/syno/bin/synosetkeyvalue "$synoinfo2" "$smp" "yes"
                enabled2="yes"
            elif [[ $setting == "yes" ]]; then
                echo -e "\nM.2 volume support already enabled in $synoinfo2"
            fi

            # Check if we enabled m2 volume support in /etc.defaults/synoinfo.conf
            setting="$(/usr/syno/bin/synogetkeyvalue $synoinfo ${smp})"
            if [[ $enabled == "yes" ]]; then
                if [[ $setting == "yes" ]]; then
                    echo -e "\nEnabled M.2 volume support in $synoinfo"
                else
                    echo -e "\n${Error}ERROR${Off} Failed to enable m2 volume support in ${synoinfo}!"
                fi
            fi

            # Check if we enabled m2 volume support in /etc/synoinfo.conf
            setting="$(/usr/syno/bin/synogetkeyvalue $synoinfo2 ${smp})"
            if [[ $enabled2 == "yes" ]]; then
                if [[ $setting == "yes" ]]; then
                    echo -e "\nEnabled M.2 volume support in $synoinfo2"
                else
                    echo -e "\n${Error}ERROR${Off} Failed to enable m2 volume support in ${synoinfo2}!"
                fi
            fi
        fi
    fi
fi


# Enable 3rd party SSD caches in DSM 7.4
if [[ $dsmversion -ge "74" ]]; then
    rulefile="/var/lib/disk-compatibility/rule_v2_host_${model}.db"
    if [[ -f "$rulefile" ]]; then
        if jq --tab '
              .drive_rule[].rules[] |=
                if .property == {"positive":{"compatibility":"support","type":"SSD"},"negative":{"vendor":["Synology"]}}
                then .actions |= (.cache_selectable="yes"
                                | .cache_rescue_selectable="yes"
                                | .legacy_cache_selectable="yes"
                                | .legacy_cache_rescue_selectable="yes")
                else . end
            ' "$rulefile" > "$rulefile.tmp"; then
            if cmp -s "$rulefile" "$rulefile.tmp"; then
                # Nothing to change
                rm -f "$rulefile.tmp"
            else
                chmod --reference="$rulefile" "$rulefile.tmp"
                chown --reference="$rulefile" "$rulefile.tmp"
                mv "$rulefile.tmp" "$rulefile"
                echo "Enabled 3rd party SSD caches in $(basename -- "$rulefile")"
            fi
        else
            rm -f "$rulefile.tmp"
            echo -e "${Error}ERROR${Off} Failed to enable 3rd party SSD caches in $(basename -- "$rulefile")"
        fi
    fi
fi


# Prevent drive db updates
if [[ $dsmversion -lt "73" ]]; then
    # Edit synoinfo.conf to prevent drive db updates
    dtu=drive_db_test_url
    url="$(/usr/syno/bin/synogetkeyvalue $synoinfo ${dtu})"
    disabled=""
    if [[ $nodbupdate == "yes" ]]; then
        if [[ ! $url ]]; then
            # Add drive_db_test_url="127.0.0.1"
            #echo 'drive_db_test_url="127.0.0.1"' >> "$synoinfo"
            /usr/syno/bin/synosetkeyvalue "$synoinfo" "$dtu" "127.0.0.1"
            # Junior boot
            #[ -d /tmpRoot ] && /tmpRoot/usr/syno/bin/synosetkeyvalue /tmpRoot/etc.defaults/synoinfo.conf "$dtu" "127.0.0.1"
            if [ -f /tmpRoot/usr/syno/bin/synosetkeyvalue ] && [ -f /tmpRoot/etc.defaults/synoinfo.conf ]; then
                /tmpRoot/usr/syno/bin/synosetkeyvalue /tmpRoot/etc.defaults/synoinfo.conf "$dtu" "127.0.0.1"
            fi
            disabled="yes"
        elif [[ $url != "127.0.0.1" ]]; then
            # Edit drive_db_test_url=
            /usr/syno/bin/synosetkeyvalue "$synoinfo" "$dtu" "127.0.0.1"
            # Junior boot
            #[ -d /tmpRoot ] && /tmpRoot/usr/syno/bin/synosetkeyvalue /tmpRoot/etc.defaults/synoinfo.conf "$dtu" "127.0.0.1"
            if [ -f /tmpRoot/usr/syno/bin/synosetkeyvalue ] && [ -f /tmpRoot/etc.defaults/synoinfo.conf ]; then
                /tmpRoot/usr/syno/bin/synosetkeyvalue /tmpRoot/etc.defaults/synoinfo.conf "$dtu" "127.0.0.1"
            fi
            disabled="yes"
        fi

        # Check if we disabled drive db auto updates
        url="$(/usr/syno/bin/synogetkeyvalue $synoinfo drive_db_test_url)"
        if [[ $disabled == "yes" ]]; then
            if [[ $url == "127.0.0.1" ]]; then
                echo -e "\nDisabled drive db auto updates."
            else
                echo -e "\n${Error}ERROR${Off} Failed to disable drive db auto updates!"
            fi
        else
            echo -e "\nDrive db auto updates already disabled."
        fi
    else
        # Re-enable drive db updates
        #if [[ $url == "127.0.0.1" ]]; then
        if [[ $url ]]; then
            # Delete "drive_db_test_url=127.0.0.1" line (inc. line break)
            sed -i "/drive_db_test_url=*/d" "$synoinfo"
            sed -i "/drive_db_test_url=*/d" /etc/synoinfo.conf

            # Check if we re-enabled drive db auto updates
            url="$(/usr/syno/bin/synogetkeyvalue $synoinfo drive_db_test_url)"
            if [[ $url != "127.0.0.1" ]]; then
                echo -e "\nRe-enabled drive db auto updates."
            else
                echo -e "\n${Error}ERROR${Off} Failed to enable drive db auto updates!"
            fi
        else
            echo -e "\nDrive db auto updates already enabled."
        fi
    fi
else
    # Is DSM 7.3 or later
    if [[ -f /var/packages/SynoOnlinePack_v3/INFO ]]; then
        SOPinfo="/var/packages/SynoOnlinePack_v3/INFO"
    elif [[ -f /var/packages/SynoOnlinePack_v2/INFO ]]; then
        SOPinfo="/var/packages/SynoOnlinePack_v2/INFO"
    else
        SOPinfo="/var/packages/SynoOnlinePack/INFO"
    fi
    SOPpkgver="$(/usr/syno/bin/synogetkeyvalue $SOPinfo version)"

    if [[ $nodbupdate == "yes" ]]; then
        if [[ ${SOPpkgver:0:4} != "9999" ]]; then
            # Prepend version with 9999
            /usr/syno/bin/synosetkeyvalue "$SOPinfo" version "9999$SOPpkgver"
            disabled="yes"
        fi

        # Check if we disabled drive db auto updates
        SOPpkgver2="$(/usr/syno/bin/synogetkeyvalue $SOPinfo version)"
        if [[ $disabled == "yes" ]]; then
            if [[ $SOPpkgver2 -gt "$SOPpkgver" ]]; then
                echo -e "\nDisabled drive db auto updates."
            else
                echo -e "\n${Error}ERROR${Off} Failed to disable drive db auto updates!"
            fi
        else
            echo -e "\nDrive db auto updates already disabled."
        fi
    else
        # Re-enable drive db updates
        if [[ ${SOPpkgver:0:4} == "9999" ]]; then
            # Remove 9999 from version
            /usr/syno/bin/synosetkeyvalue "$SOPinfo" version "${SOPpkgver:4}"

            # Check if we re-enabled drive db auto updates
            SOPpkgver2="$(/usr/syno/bin/synogetkeyvalue $SOPinfo version)"
            if [[ ${SOPpkgver2:0:4} != "9999" ]]; then
                echo -e "\nRe-enabled drive db auto updates."
            else
                echo -e "\n${Error}ERROR${Off} Failed to enable drive db auto updates!"
            fi
        else
            echo -e "\nDrive db auto updates already enabled."
        fi
    fi
fi


# Optionally disable "support_wdda"
setting="$(/usr/syno/bin/synogetkeyvalue $synoinfo support_wdda)"
if [[ $wdda == "no" ]]; then
    if [[ $setting == "yes" ]]; then
        # Disable support_wdda
        /usr/syno/bin/synosetkeyvalue "$synoinfo" support_wdda "no"
        setting="$(/usr/syno/bin/synogetkeyvalue "$synoinfo" support_wdda)"
        if [[ $setting == "no" ]]; then
            echo -e "\nDisabled support WDDA."
        fi
    elif [[ $setting == "no" ]]; then
        echo -e "\nSupport WDDA already disabled."
    fi
fi


# Enable creating pool on drives in M.2 adaptor card
if [[ -f "$strgmgr" && $buildnumber -gt 42962 ]]; then
    # DSM 7.1.1 and later
    if [[ ${#m2cards[@]} -gt "0" || $forcepci == "yes" ]]; then

        if grep -q 'notSupportM2Pool_addOnCard' "$strgmgr"; then
            # Backup storage_panel.js"

            if [[ $buildnumber -gt 64570 ]]; then
                # DSM 7.2.1 and later
                strgmgrver="$(/usr/syno/bin/synopkg version StorageManager)"
            elif [[ $buildnumber -ge 42962 ]]; then
                # DSM 7.1.1 to 7.2
                strgmgrver="${buildnumber}${smallfixnumber}"
            fi

            echo ""
            if [[ ! -f "${strgmgr}.$strgmgrver" ]]; then
                if cp -p "$strgmgr" "${strgmgr}.$strgmgrver"; then
                    echo -e "Backed up $(basename -- "$strgmgr")"
                else
                    echo -e "${Error}ERROR${Off} Failed to backup $(basename -- "$strgmgr")!"
                fi
            fi

            sed -i 's/notSupportM2Pool_addOnCard:this.T("disk_info","disk_reason_m2_add_on_card"),//g' "$strgmgr"
            sed -i 's/},{isConditionInvalid:0<this.pciSlot,invalidReason:"notSupportM2Pool_addOnCard"//g' "$strgmgr"
            # Check if we edited file
            if ! grep -q 'notSupportM2Pool_addOnCard' "$strgmgr"; then
                echo -e "Enabled creating pool on drives in M.2 adaptor card."
            else
                echo -e "${Error}ERROR${Off} Failed to enable creating pool on drives in M.2 adaptor card!"
            fi
        else
            echo -e "\nCreating pool in UI on drives in M.2 adaptor card already enabled."
        fi
    fi
fi


# Optionally update IronWolf Health Management
if [[ $arch == "x86_64" ]]; then
    if [[ $ihm == "yes" ]]; then
        setting="$(/usr/syno/bin/synogetkeyvalue $synoinfo support_ihm)"
        if [[ $setting != "yes" ]]; then
            # Enable support_ihm
            /usr/syno/bin/synosetkeyvalue "$synoinfo" support_ihm "yes"
            setting="$(/usr/syno/bin/synogetkeyvalue "$synoinfo" support_ihm)"
            if [[ $setting == "yes" ]]; then
                echo -e "\nEnabled support IronWolf Health Management."
            fi
        else
            echo -e "\nSupport IronWolf Health Management already enabled."
        fi

        if [[ ! -f /usr/syno/sbin/dhm_tool ]]; then
            # Install dhm_tool on models without it ('22 series and newer)
            # Untested
            md5hash="cf67c1d5006913297f85ca7f9d1795ba"
            branch="main"
            file_url="https://raw.githubusercontent.com/${repo}/${branch}/bin/dhm_tool"
            # install_binfile <file> <file-url> <destination> <chmod> <bundled-path> <hash>
            install_binfile dhm_tool "$file_url" /usr/syno/sbin/dhm_tool "755" bin/dhm_tool "$md5hash"
        else
            # Check if dhm_tool needs updating
            dhm_version="$(dhm_tool --version | grep "Utility Version" | awk '{print $NF}')"
            if ! printf "%s\n%s\n" "2.5.1" "$dhm_version" |
                sort --check=quiet --version-sort >/dev/null ; then

                # Backup existing dhm_tool
                backupdb "/usr/syno/sbin/dhm_tool"

                # Update dhm_tool
                md5hash="cf67c1d5006913297f85ca7f9d1795ba"
                branch="main"
                file_url="https://raw.githubusercontent.com/${repo}/${branch}/bin/dhm_tool"
                # install_binfile <file> <file-url> <destination> <chmod> <bundled-path> <hash>
                install_binfile dhm_tool "$file_url" /usr/syno/sbin/dhm_tool "755" bin/dhm_tool "$md5hash"

                # Check dhm_tool updated
                dhm_version="$(dhm_tool --version | grep "Utility Version" | awk '{print $NF}')"
                if [[ $dhm_version == "2.5.1" ]]; then
                    echo "Updated IronWolf Health Management."
                else
                    echo "${Error}ERROR${Off} Failed to update IronWolf Health Management!"
                fi
            else
                echo "IronWolf Health Management already updated."
            fi
        fi
    fi
fi


#------------------------------------------------------------------------------
# Finished

show_changes(){  
    # $1 is drive_model,firmware_version,size_gb
    drive_model="$(printf "%s" "$1" | cut -d"," -f 1)"
    echo -e "\n$drive_model:"
    jq -r --arg drive_model "$drive_model" '.disk_compatbility_info[$drive_model]' "${db1list[0]}"
}

# Show the changes
if [[ ${showedits,,} == "yes" ]]; then
    # HDDs/SSDs
    for d in "${hdds[@]}"; do
        show_changes "$d"
    done

    # NVMe drives
    for d in "${nvmes[@]}"; do
        show_changes "$d"
    done
fi

# Ensure /run/synostorage/disks/<drive=id>/compatibility_action exists
# Needed in DSM 7.4 if support_disk_compatibility="no" in synoinfo.conf changed to yes
if [[ $sdc_reenabled == "yes" && -f /usr/syno/sbin/synostgdisk ]]; then
    # First check after re-enabling creates the per-drive files
    /usr/syno/sbin/synostgdisk --check-all-disks-compatibility >/dev/null 2>&1
fi

# Make Synology check disk compatibility
if [[ -f /usr/syno/sbin/synostgdisk ]]; then  # DSM 6.2.3 does not have synostgdisk
    /usr/syno/sbin/synostgdisk --check-all-disks-compatibility
    status=$?
    if [[ $status -eq "0" ]]; then
        echo -e "\nDSM successfully checked disk compatibility."
        rebootmsg=yes  # Show reboot message at end
    else
        # Ignore DSM 6.2.4 as it returns 255 for "synostgdisk --check-all-disks-compatibility"
        # and DSM 6.2.3 and lower have no synostgdisk command
        if [[ $dsm -gt "6" ]]; then
            echo -e "\nDSM ${Red}failed${Off} to check disk compatibility with exit code $status"
            rebootmsg=yes  # Show reboot message at end
        fi
    fi
fi

# Enable creating M.2 storage pool and volume in Storage Manager
for d in /sys/block/nvme*; do
    # $d is /sys/block/nvme0n1 etc
    if [[ $d =~ nvme[0-9][0-9]?n[0-9][0-9]?$ ]]; then
        m2_pool_support "$d"
    fi
done

# Show TRIM warning if required
if [[ $show_trim_warning == "yes" ]]; then
    ding
    echo -e "\n${Warn}WARNING${Off} Enabling SSD TRIM on drives in RAID 5, 6 or SHR with 3 more drives can"
    echo "result in data loss if the SSD/NVMe drives marks trimmed blocks as released."
    echo "SSDs that use Method 1 are okay. Do NOT enable TRIM for SSDs that use Method 2."
    echo "See Why_is_SSD_TRIM_available_only_for_SSDs_in_the_compatibility_list here:"
    echo "https://tinyurl.com/ssd-trim"
fi

echo ""

#------------------------------------------------------------------------------
# Code to start NVMe volume packages that were stopped by syno_hdd_shutdown if
# NVMe volume is writable after reboot and --reboot option used in boot-up task

progbar(){ 
    # $1 is pid of process
    # $2 is string to echo
    string="$2"
    local dots
    local progress
    dots=""
    while [[ -d /proc/$1 ]]; do
        dots="${dots}."
        progress="$dots"
        if [[ ${#dots} -gt "10" ]]; then
            dots=""
            progress="           "
        fi
        echo -ne "  ${2}$progress\r"; /usr/bin/sleep 0.3
    done
}

progstatus(){ 
    # $1 is return status of process
    # $2 is string to echo
    # $3 line number function was called from
    if [[ $1 == "0" ]]; then
        echo -e "$2            "
    else
        ding
        echo -e "Line ${LINENO}: ERROR $2 failed!"
        echo "${FUNCNAME[0]} called from ${FUNCNAME[1]} $3 ($scriptver)"
        if [[ $exitonerror != "no" ]]; then
            exit 1  # Skip exit if exitonerror != no
        fi
    fi
    exitonerror=""
}

package_status(){ 
    # $1 is package name
    synopkg status "$1" >/dev/null
    code="$?"
    # DSM 7.2       0 = started, 55 = starting, 17 = stopped, 255 = not_installed, 150 = broken
    # DSM 6 to 7.1  0 = started,  4 = starting,  3 = stopped,   4 = not_installed, 150 = broken
    if [[ $code == "0" ]]; then
        #echo "$1 is started"  # debug
        return 0
    elif [[ $code == "55" ]]; then
        #echo "$1 is starting"  # debug
        return 55
    elif [[ $code == "17" ]] || [[ $code == "3" ]]; then
        #echo "$1 is stopped"  # debug
        return 1
    elif [[ $code == "255" ]] || [[ $code == "4" ]]; then
        #echo "$1 is not installed"  # debug
        return 255
    elif [[ $code == "150" ]]; then
        #echo "$1 is broken"  # debug
        return 150
    else
        return "$code"
    fi
}

package_is_running(){ 
    # $1 is package name
    synopkg is_onoff "$1" >/dev/null
    code="$?"
    return "$code"
}

wait_status(){ 
    # Wait for package to finish stopping or starting
    # $1 is package
    # $2 is start or stop
    local num
    if [[ $2 == "start" ]]; then
        state="0"
    elif [[ $2 == "stop" ]]; then
        state="1"
    fi
    if [[ $state == "0" ]] || [[ $state == "1" ]]; then
        num="0"
        package_status "$1"
        while [[ $? != "$state" ]]; do
            sleep 1
            num=$((num +1))
            if [[ $num -gt "20" ]]; then
                break
            fi
            package_status "$1"
        done
    fi
}

package_start(){ 
    # $1 is package name
    # $2 is package display name
    if [[ ${#pkg_start_array[@]} -gt "1" ]]; then
        /usr/syno/bin/synopkg start "$1" >/dev/null &
    else
        # Only timeout if there are other packages to process
        #timeout 5m /usr/syno/bin/synopkg start "$1" >/dev/null &
        # Docker can take 15 minutes to start 70 containers
        timeout 30m /usr/syno/bin/synopkg start "$1" >/dev/null &
    fi
    pid=$!
    if [[ "$sch_task" != "yes" ]]; then
        string="Starting $2"
        if [[ -t 1 ]]; then
            progbar "$pid" "$string"
        else
            echo "$string"
        fi
        exitonerror="no"
        wait "$pid"
        progstatus "$?" "$string" "line ${LINENO}"
    else
        echo "Starting $2"
        wait "$pid"
    fi

    # Allow package processes to finish starting
    wait_status "$1" start &
    pid=$!
    if [[ "$sch_task" != "yes" ]]; then
        string="Waiting for $2 to start"
        if [[ -t 1 ]]; then
            progbar "$pid" "$string"
        else
            echo "$string"
        fi
        exitonerror="no"
        wait "$pid"
        progstatus "$?" "$string" "line ${LINENO}"
    else
        wait "$pid"
    fi
}

shutdown_log="${scriptpath}/syno_hdd_shutdown.log"

volume_is_writable(){ 
    # $1 is volume path. e.g. /volume3
    # Only DSM 7+ synostgvolume has --is-writable option
    if [[ $dsm -gt "6" ]]; then
        synostgvolume --is-writable "$1" 2>/dev/null
    else  # DSM 6
        grep "[[:space:]]rw[[:space:],]" /proc/mounts | grep -q "$1"
    fi
}

read_shutdown_log(){ 
    # Get NVMe and eunit volumes, and the packages to start, from syno_hdd_shutdown.log
    # Sets arrays volumes_array and pkg_start_array
    # Returns 0 if log has volumes, or 1 if no log or no volumes
    local line
    volumes_array=()
    pkg_start_array=()

    if [[ ! -f "$shutdown_log" ]]; then
        echo -e "\nNo syno_hdd_shutdown.log found"
        return 1
    fi

    while IFS= read -r line || [[ -n $line ]]; do
        # Skip volumes= line and blank lines
        if [[ ${line:0:8} != "volumes=" && -n $line ]]; then
            pkg_start_array+=("$line")
        fi
    done < "$shutdown_log"

    # Drop packages that are no longer installed (or their volume was deleted)
    local kept=() p
    for p in "${pkg_start_array[@]}"; do
        [[ -f /var/packages/${p}/INFO ]] && kept+=("$p")
    done
    pkg_start_array=("${kept[@]}")
    if [[ ${#pkg_start_array[@]} -lt 1 ]]; then
        rm -f "$shutdown_log"   # Nothing left to start
        return 1
    fi

    # Volumes of the remaining packages
    local derived=($(for p in "${pkg_start_array[@]}"; do
        readlink "/var/packages/${p}/target" | cut -d'/' -f1,2
    done | grep . | sort -u))
    [[ ${#derived[@]} -gt 0 ]] && volumes_array=("${derived[@]}")

    if [[ ${#volumes_array[@]} -lt 1 ]]; then
        echo "Could not determine the volumes of the packages to start"
        return 1
    fi
    return 0
}

volumes_are_writable(){ 
    # Check all volumes in volumes_array are writable
    # Sets array online_volumes_array
    # Returns 0 if all volumes are writable, or 1 if any are not
    local v
    online_volumes_array=()

    for v in "${volumes_array[@]}"; do
        if volume_is_writable "$v"; then
            online_volumes_array+=("$v")
        else
            echo "$v not writable"
        fi
    done

    if [[ ${#volumes_array[@]} != "${#online_volumes_array[@]}" ]]; then
        echo "Not all required volumes are writable"
        reboot_needed="yes"
        return 1
    fi
    return 0
}

start_nvme_packages(){ 
    # Start packages in pkg_start_array that syno_hdd_shutdown stopped
    local pkg pkg_name unstarted=0

    echo -e "\nStarting packages installed on NVMe volumes: ${volumes_array[*]}"

    for pkg in "${pkg_start_array[@]}"; do
        # Skip packages that have been uninstalled
        [[ -f /var/packages/${pkg}/INFO ]] || continue

        pkg_name="$(synogetkeyvalue "/var/packages/${pkg}/INFO" displayname)"
        if [[ -z "$pkg_name" ]]; then
            pkg_name="$(synogetkeyvalue "/var/packages/${pkg}/INFO" package)"
        fi
        if ! package_is_running "$pkg"; then
            #echo "Starting $pkg_name"
            package_start "$pkg" "$pkg_name"
            package_is_running "$pkg" || unstarted=$((unstarted +1))
        else
            echo "$pkg_name is already running."
        fi
    done

    # Log has done its job once every package is running
    if [[ $unstarted -eq 0 ]]; then
        rm -f "$shutdown_log"
    fi
}

# Start NVMe volume packages if volumes are writable
# Use return, not exit, so the reboot code below still runs
if [[ $scheduler_type != "shutdown" ]]; then
    if read_shutdown_log; then
        if volumes_are_writable; then
            start_nvme_packages
        fi
    fi
fi


# Show reboot message or reboot cleanly once if needed
if [[ $do_reboot == "yes" && $sch_task == "yes" && $scheduler_type == "bootup" ]]; then
    previous_build="$(/usr/syno/bin/synogetkeyvalue "$reboot_file" dsm_build)"
    if [[ ! $previous_build =~ ^[0-9]+$ ]]; then
        /usr/syno/bin/synosetkeyvalue "$reboot_file" dsm_build "$buildnumber"
        if [[ $rebootmsg == "yes" ]]; then
            # Show reboot message if required
            echo -e "\nYou may need to ${Cyan}reboot the Synology${Off} to see the changes."
        fi
    elif [[ $buildnumber =~ ^[0-9]+$ && $((10#$buildnumber)) -gt $((10#$previous_build)) ]]; then
        /usr/syno/bin/synosetkeyvalue "$reboot_file" dsm_build "$buildnumber"  # Update buildnumber
        if [[ "$(/usr/syno/bin/synogetkeyvalue "$reboot_file" dsm_build)" == "$buildnumber" ]]; then
            if [[ $reboot_needed == "yes" ]]; then
                echo -e "\nDSM has updated from build $previous_build to $buildnumber"
                echo "Rebooting..."
                sync
                /usr/syno/sbin/synoshutdown --reboot >/dev/null
                exit
            fi
        else
            echo -e "\n${Error}ERROR${Off} Failed to save DSM build number so NOT rebooting automatically"
            echo -e "You need to ${Cyan}reboot the Synology${Off} to see the changes."
        fi
    fi
elif [[ $dsm -eq "6" || $rebootmsg == "yes" ]]; then
    # Show reboot message if required
    echo -e "\nYou may need to ${Cyan}reboot the Synology${Off} to see the changes."
fi

# Update reboot_file
if [[ $scheduler_type != "shutdown" ]]; then
    /usr/syno/bin/synosetkeyvalue "$reboot_file" dsm_build "$buildnumber"
fi

exit

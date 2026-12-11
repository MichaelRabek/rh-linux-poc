#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-3.0+
# Copyright (C) 2023 John Meneghini <jmeneghi@redhat.com> All rights reserved.
#
# vim: set tabstop=4 shiftwidth=4 expandtab :
#

DIR="$( cd "$( dirname "${BASH_SOURCE[0]}" )" && pwd )"
#echo "DIR = $DIR"
. $DIR/defaults.sh
. $DIR/vm-lib/colors.sh

# Configuraiton
MODES="quickstart|user|devel|devel_ssh|env|virt|edk2|edk2_zip|net|router"
MODE="user"

set -e

display_help() {
        echo
        echo " Usage: ${0##*/} [-h] <$MODES>"
        echo
        echo "  -h            : display this help"
        echo ""
        echo "  quickstart    : runs user, virt, net, edk2_zip"
        echo "  user          : setup basic user environment (default)"
        echo "  devel         : setup development environment https"
        echo "  devel_ssh     : setup development environment with ssh"
        echo "  env           : initialize the .env environment"
        echo "  virt          : install qemu-kvm environment "
        echo "  edk2_zip      : install lastest timberland-sig edk2 release"
        echo "  edk2          : git clone timberland-sig edk2 repo"
        echo "                : - build and install artifacts in the host-vm directory"
        echo "  net           : configure network environment "
        echo "                : - script prompts for \"bridged\" primary interface."
        echo "                :   Enter \"none\" to skip primary interace reconfiguration."
        echo "  router [dynamic|static]"
        echo "                : configure the router (container) acting as a gateway"
        echo "                : between the host-vm and target-vm"
        echo "                : - dynamic: deploy DHCP server"
        echo "                : - static: skip DHCP server deployment (default)"
        echo ""
        echo " Examples: "
        echo "  Install qemu and configure hypervisor networks"
        echo "       ./${0##*/} virt "
        echo "       ./${0##*/} net "
        exit 1
}

install_user() {
    echo " : Installing user environment"

    if [ ! -f .usr ]; then
        sudo dnf install -y vim git wget ethtool net-tools zip unzip NetworkManager \
            lorax-lmc-novirt pykickstart openssl make python3-pytest python3-jsonschema \
            python3 python3-blessed python3-paramiko python3-scp python3-dotenv xterm xorg-x11-xauth \
            tcpdump wireshark
        sudo dnf group install -y development-tools
        touch .usr
    else
        echo " : Nothing to do!"
    fi

    git submodule update --init host-vm/nvmeof-utils
}

install_devel_pkgs() {
    if [ ! -f .edk2pkgs ]; then
        sudo dnf install -y asciidoc audit-libs-devel binutils-devel elfutils-devel java-devel kabi-dw libcap-devel \
            libcap-ng-devel libmnl-devel llvm ncurses-devel newt-devel nss-tools numactl-devel pciutils-devel perl perl-generators \
            pesign python3-devel python3-docutils xmlto rpm-build yum-utils sg3_utils dwarves libbabeltrace-devel libbpf-devel openssl-devel \
            wget bison acpica-tools binutils gcc gcc-c++ asciidoctor keyutils-libs-devel meson cmake dbus-devel libuuid libuuid-devel \
            json-c-devel json-c json-c-doc clang openssl kmod-devel python3-sphinx python3-sphinx_rtd_theme swig \
            systemd-devel mock lorax tar gpg pciutils copr-cli nvme-cli nasm \
            createrepo_c genisoimage isomd5sum xorriso syslinux rpmdevtools
        sudo usermod -a -G mock $USER
        touch .edk2pkgs
    fi
}


# Make sure the lorax Copr repo is enabled and lorax is up to date.
# This deliberately runs on every invocation, independent of the .devel
# lock file, so that a new lorax build gets picked up.
install_lorax_copr() {
    local repo_id="copr:${LORAX_COPR_HUB}:${LORAX_COPR_REPO/\//:}"

    if dnf repolist --enabled 2>/dev/null | grep -q "^${repo_id}[[:space:]]"; then
        echo " : Copr repo $LORAX_COPR_REPO is already enabled"
    else
        echo " : enabling Copr repo $LORAX_COPR_REPO"
        sudo dnf -y copr enable "$LORAX_COPR_REPO"
    fi

    echo " : upgrading lorax"
    sudo dnf -y upgrade lorax
}

install_devel() {
    install_user

    install_lorax_copr

    if [ ! -f .devel ]; then
        echo " : Installing developer environment"

        install_devel_pkgs

        if [ ! -f ~/.gitconfig ]; then
            echo " : You must setup ~/.gitconfig"
            exit 1
        fi

        if [ ! -d ~/.ssh ]; then
            echo " : You must setup setup ~/.ssh"
            exit 1
        else
            rc=0
            ssh -o StrictHostKeyChecking=no -T git@github.com || rc=$?
            if [ $rc -ne 1 ]; then
                echo " : You must setup your ssh key for github.com"
                exit 1
            fi
        fi

        if [ ! -f ~/.config/copr ]; then
            echo " : You must setup setup ~/.config/copr"
            exit 1
        fi

        FOO="$(copr-cli whoami)"
        if [ -z "$FOO" ]; then
            echo " : No copr user found! "
            exit 1
        fi

        touch .devel
    fi

    git submodule update --init --recursive

}

install_devel_ssh() {
    install_devel
    git -C nvme_rpm/nvme-cli config url."ssh://git@github.com/timberland-sig".insteadOf https://github.com/timberland-sig
    git -C dracut_rpm/dracut-ng config url."ssh://git@github.com/timberland-sig".insteadOf https://github.com/timberland-sig
    git -C host-vm/nvmeof-utils config url."ssh://git@github.com/timberland-sig".insteadOf https://github.com/timberland-sig
    git -C redhat/rpms/nvme-cli config url."ssh://git@github.com/linux-nvme".insteadOf https://github.com/linux-nvme

    if [ -d edk2 ]; then
        git -C edk2/edk2 config url."ssh://git@github.com/timberland-sig".insteadOf https://github.com/timberland-sig
    fi
}

install_env() {
    if [ ! -f .macaddr ]; then

        if [ ! -f .env ]; then
            cp -fv .env.example .env
        fi

        MACS=""
        FOO="$(./gen_macaddr.py)"
        if [ -z "$FOO" ]; then
            echo " : gen_macaddr.py failed! "
            exit 1
        else
            sed -i "s/^HOST_MAC1.*/HOST_MAC1\=\"$FOO\"/" .env
            echo " : set HOST_MAC1 to $FOO"
            MACS="$MACS $FOO"
        fi
        FOO="$(./gen_macaddr.py)"
        if [ -z "$FOO" ]; then
            echo " : gen_macaddr.py failed! "
            exit 1
        else
            sed -i "s/^HOST_MAC2.*/HOST_MAC2\=\"$FOO\"/" .env
            echo " : set HOST_MAC2 to $FOO"
            MACS="$MACS $FOO"
        fi
        FOO="$(./gen_macaddr.py)"
        if [ -z "$FOO" ]; then
            echo " : gen_macaddr.py failed! "
            exit 1
        else
            sed -i "s/^HOST_MAC3.*/HOST_MAC3\=\"$FOO\"/" .env
            echo " : set HOST_MAC3 to $FOO"
            MACS="$MACS $FOO"
        fi
        FOO="$(./gen_macaddr.py)"
        if [ -z "$FOO" ]; then
            echo " : gen_macaddr.py failed! "
            exit 1
        else
            sed -i "s/^TARGET_MAC1.*/TARGET_MAC1\=\"$FOO\"/" .env
            echo " : set TARGET_MAC1 to $FOO"
            MACS="$MACS $FOO"
        fi
        FOO="$(./gen_macaddr.py)"
        if [ -z "$FOO" ]; then
            echo " : gen_macaddr.py failed! "
            exit 1
        else
            sed -i "s/^TARGET_MAC2.*/TARGET_MAC2\=\"$FOO\"/" .env
            echo " : set TARGET_MAC3 to $FOO"
            MACS="$MACS $FOO"
        fi
        FOO="$(./gen_macaddr.py)"
        if [ -z "$FOO" ]; then
            echo " : gen_macaddr.py failed! "
            exit 1
        else
            sed -i "s/^TARGET_MAC3.*/TARGET_MAC3\=\"$FOO\"/" .env
            echo " : set TARGET_MAC3 to $FOO"
            MACS="$MACS $FOO"
        fi

        if [ "$(printf '%s\n' $MACS | sort -u | wc -l)" -ne 6 ]; then
            error "duplicate MAC address generated in .env, aborting!"
        fi

        FOO="$(uuidgen)"
        if [ -z "$FOO" ]; then
            echo " : uuidgen failed! "
            exit 1
        else
            sed -i "s/^HOST_SYS_UUID.*/HOST_SYS_UUID\=\"$FOO\"/" .env
            echo " : set HOST_SYS_UUID to $FOO"
        fi
        FOO="$(uuidgen)"
        if [ -z "$FOO" ]; then
            echo " : uuidgen failed! "
            exit 1
        else
            sed -i "s/^TARGET_SYS_UUID.*/TARGET_SYS_UUID\=\"$FOO\"/" .env
            echo " : set TARGET_SYS_UUID to $FOO"
        fi

        touch .macaddr
    else
            echo " : Nothing to do!"
    fi
}

install_network() {

    echo " : setup bridged network environment"

    source $DIR/vm-lib/common.sh

    bridge_iface --optional "$BRIDGE0_NAME" "$1" "$2"

    ip -h -c -o -br address show ${BRIDGE0_NAME} 2>/dev/null || true

    if ! nmcli dev show "$BRIDGE1_NAME" &>/dev/null ; then
	    bridge_iface "$BRIDGE1_NAME" "$3" "$4"
        ip -h -c -o -br address show "$BRIDGE1_NAME"
    fi

    if ! nmcli dev show "$BRIDGE2_NAME" &>/dev/null ; then
	    bridge_iface "$BRIDGE2_NAME" "$5" "$6"
        ip -h -c -o -br address show "$BRIDGE2_NAME"
    fi

    echo "Network interfaces configured!"

    # Make SSH key for password-less login
    make --makefile="$DIR/vm-lib/Makefile" .ssh/id_ecdsa
}

setup_router() {
	local router_mode="${1:-static}"
	echo " : creating virtual bridges"

	# Target <-> router bridges
	sudo nmcli conn add type bridge ifname "$VIRT_TARGET_BRIDGE_NAME0" con-name "$VIRT_TARGET_BRIDGE_NAME0" stp yes
	sudo nmcli conn add type bridge ifname "$VIRT_TARGET_BRIDGE_NAME1" con-name "$VIRT_TARGET_BRIDGE_NAME1" stp yes
	sudo nmcli conn add type bridge ifname "$VIRT_TARGET_BRIDGE_NAME2" con-name "$VIRT_TARGET_BRIDGE_NAME2" stp yes

	# Router <-> host bridges
	sudo nmcli conn add type bridge ifname "$VIRT_HOST_BRIDGE_NAME0" con-name "$VIRT_HOST_BRIDGE_NAME0" stp yes
	sudo nmcli conn add type bridge ifname "$VIRT_HOST_BRIDGE_NAME1" con-name "$VIRT_HOST_BRIDGE_NAME1" stp yes
	sudo nmcli conn add type bridge ifname "$VIRT_HOST_BRIDGE_NAME2" con-name "$VIRT_HOST_BRIDGE_NAME2" stp yes

	# Start the router
	make -C router start
    ( cd router && ./netsetup.sh "$router_mode" )
}

install_router() {
    local router_mode="${1:-static}"

    if [[ "$router_mode" != "dynamic" && "$router_mode" != "static" ]]; then
        echo "  Invalid router mode: $router_mode" >&2
        echo "  Must be 'dynamic' or 'static'" >&2
        echo "  Try: \"$0 -h\"" >&2
        exit 1
    fi

    if ! command -v incus ; then
        # Check if 'root' already has a subordinate UID mapping
        if ! grep -q "^root:" /etc/subuid; then
            echo "Creating SubUID mapping for root..."
            sudo usermod --add-subuids 1000000-1065535 root
        fi

        # Check if 'root' already has a subordinate GID mapping
        if ! grep -q "^root:" /etc/subgid; then
            echo "Creating SubGID mapping for root..."
            sudo usermod --add-subgids 1000000-1065535 root
        fi

        sudo dnf install -y incus btrfs-progs

        sudo systemctl enable --now incus.socket
        sudo systemctl enable --now incus

        # Enable container launch without sudo
        sudo usermod -aG incus-admin $USER

        echo " : initializing incus"
        sudo incus admin init --auto
        set +e
        # Add the default storage pool to the 'default' profile
        sudo incus storage create default btrfs
        sudo incus profile device add default root disk path=/ pool=default
        # Add the default network bridge to the 'default' profile
        sudo incus network create incusbr0 ipv4.address=auto ipv6.address=none
        sudo incus profile device add default eth0 nic network=incusbr0 name=eth0
        set -e

        if [ "$(firewall-cmd --state)" = "running" ] ; then
            # Relax firewall rules for DHCP assignment
            echo " : enabling incus in firewalld"
            sudo firewall-cmd --zone=trusted --change-interface=incusbr0 --permanent
            sudo firewall-cmd --reload
            sudo systemctl restart incus
        fi

        echo " : incus installed successfully!"
    fi

    export $(compgen -v)
    export -f setup_router
    sg incus-admin -c "setup_router \"$router_mode\""
}

install_virt() {
    if ! command -v qemu-system-x86_64 ; then
        sudo dnf install -y qemu-kvm qemu-img
    fi

    # Install aarch64 system emulator for cross-architecture host-vm
    if [ "$HOST_VM_ARCH" = "aarch64" ] && ! command -v qemu-system-aarch64 ; then
        sudo dnf install -y qemu-system-aarch64-core
    fi

    echo "allow all" > /tmp/bridge.conf
    sudo cp -fv /tmp/bridge.conf /etc/qemu/bridge.conf
    sudo chmod 4755 /usr/libexec/qemu-bridge-helper
}

clean_edk2() {
    local arch="${1:-$HOST_VM_ARCH}"
    pushd $DIR
    if [ ! -d ISO ]; then
        mkdir -p ISO
    else
        rm -f  ISO/OVMF_CODE.fd
        rm -f  ISO/OVMF_VARS.fd
        rm -f  ISO/NvmeOfCli.efi
        rm -f  ISO/VConfig.efi
        rm -f  "ISO/OVMF_CODE.${arch}.fd"
        rm -f  "ISO/OVMF_VARS.${arch}.fd"
        rm -f  "ISO/NvmeOfCli.${arch}.efi"
        rm -f  "ISO/VConfig.${arch}.efi"
    fi
    popd
}

install_edk2_to_host() {
    local arch="${1:-$HOST_VM_ARCH}"
    pushd $DIR

    if [ ! -f "ISO/OVMF_CODE.${arch}.fd" ]; then
        echo "file ISO/OVMF_CODE.${arch}.fd not found!"
        exit 1
    fi

    rm -f  host-vm/OVMF_CODE.fd
    rm -f  host-vm/vm_vars.fd
    rm -f  host-vm/eficonfig/NvmeOfCli.efi
    rm -f  host-vm/eficonfig/VConfig.efi
    cp -fv "ISO/OVMF_CODE.${arch}.fd" "host-vm/OVMF_CODE.${arch}.fd"
    cp -fv "ISO/OVMF_VARS.${arch}.fd" "host-vm/OVMF_VARS.${arch}.fd"
    cp -fv "ISO/NvmeOfCli.${arch}.efi" "host-vm/eficonfig/NvmeOfCli.${arch}.efi"
    cp -fv "ISO/VConfig.${arch}.efi" "host-vm/eficonfig/VConfig.${arch}.efi"
    popd
}

install_edk2() {
    pushd $DIR

    install_devel_pkgs

    if [ ! -d edk2 ]; then
        mkdir -p edk2
        pushd edk2
        # Timberland currently has two different release candidate branches to test.
        # Either one of these branches should work.
        #  Note: replace http for git@github.com:timberland-sig/edk2.git with
        #  git config url."ssh://git@github.com/timberland-sig".insteadOf https://github.com/timberland-sig

        git clone -b "$EDK2_REPO_BRANCH" "$EDK2_REPO_URL"
        pushd edk2
        git submodule update --init --recursive
        popd
        popd
    fi

    # Set architecture-dependent build parameters
    local edk2_build_arch edk2_build_pkg edk2_build_dir edk2_fv_code edk2_fv_vars edk2_efi_dir
    case "$HOST_VM_ARCH" in
        x86_64)
            edk2_build_arch="X64"
            edk2_build_pkg="OvmfPkg/OvmfPkgX64.dsc"
            edk2_build_dir="Build/OvmfX64/DEBUG_GCC"
            edk2_fv_code="FV/OVMF_CODE.fd"
            edk2_fv_vars="FV/OVMF_VARS.fd"
            edk2_efi_dir="X64"
            ;;
        aarch64)
            edk2_build_arch="AARCH64"
            edk2_build_pkg="ArmVirtPkg/ArmVirtQemu.dsc"
            # NB: ArmVirtQemu.dsc spells OUTPUT_DIRECTORY "ArmVirtQemu-AArch64",
            # not "-AARCH64" -- the path is case sensitive.
            edk2_build_dir="Build/ArmVirtQemu-AArch64/DEBUG_GCC"
            edk2_fv_code="FV/QEMU_EFI.fd"
            edk2_fv_vars="FV/QEMU_VARS.fd"
            edk2_efi_dir="AARCH64"
            # Install cross-compiler if not present
            if ! command -v aarch64-linux-gnu-gcc &>/dev/null ; then
                sudo dnf install -y gcc-aarch64-linux-gnu
            fi
            export GCC_AARCH64_PREFIX=aarch64-linux-gnu-
            ;;
        *)
            echo "Error: Unsupported HOST_VM_ARCH: $HOST_VM_ARCH"
            exit 1
            ;;
    esac

    pushd edk2/edk2
    make -C BaseTools clean
    rm -rf Build
    rm -f build.log
    make -C BaseTools
    source edksetup.sh
    build -t GCC -a "$edk2_build_arch" -p "$edk2_build_pkg" -D NETWORK_SNP_ENABLE=FALSE -D NETWORK_IP6_ENABLE=FALSE \
        -D NETWORK_ISCSI_ENABLE=FALSE -D NETWORK_PXE_BOOT_ENABLE=FALSE 2>&1 | tee -a build.log

    if [ ! -d "$edk2_build_dir" ]; then
        echo "Error: build output directory $PWD/$edk2_build_dir not found"
        echo "       check OUTPUT_DIRECTORY in $edk2_build_pkg and see build.log"
        exit 1
    fi

    clean_edk2

    rm -f  $DIR/ISO/$OVMF_ZIP

    cp -fv "$edk2_build_dir/$edk2_fv_code" "$DIR/ISO/OVMF_CODE.${HOST_VM_ARCH}.fd"
    cp -fv "$edk2_build_dir/$edk2_fv_vars" "$DIR/ISO/OVMF_VARS.${HOST_VM_ARCH}.fd"
    cp -fv "$edk2_build_dir/$edk2_efi_dir/VConfig.efi" "$DIR/ISO/VConfig.${HOST_VM_ARCH}.efi"
    cp -fv "$edk2_build_dir/$edk2_efi_dir/NvmeOfCli.efi" "$DIR/ISO/NvmeOfCli.${HOST_VM_ARCH}.efi"

    install_edk2_to_host

    popd
}

install_edk2_zip() {
    pushd $DIR

    clean_edk2 x86_64

    if [ ! -f ISO/$OVMF_ZIP ]; then
        pushd ISO
        wget --no-check-certificate  $OVMF_URL/$OVMF_ZIP
        popd
    fi

    if [ ! -f ISO/OVMF_CODE.x86_64.fd ]; then
        pushd ISO
        unzip $OVMF_ZIP
        # Rename to architecture-qualified names
        mv -f OVMF_CODE.fd OVMF_CODE.x86_64.fd
        mv -f OVMF_VARS.fd OVMF_VARS.x86_64.fd
        mv -f NvmeOfCli.efi NvmeOfCli.x86_64.efi
        mv -f VConfig.efi VConfig.x86_64.efi
        popd
    fi

    install_edk2_to_host x86_64

    popd
}

while getopts "h" opt; do
        case "${opt}" in
                h)
                        display_help >&2
                        exit 0
                ;;
                *)
                        echo "  Invalid argument: -$OPTARG" >&2
                        echo "  Try: \"$0 -h\"" >&2
                        exit 1
                ;;
        esac
done

shift "$((OPTIND-1))"   # Discard the options and sentinel --
MODE=$(echo "$@" | tr -t '/' ' ' | awk '{print $1}')

if [ -z "${MODE}" ]; then
     echo "Try: \"$0 -h\"" >&2
fi

shift 1
NEWARGS="$@"

case "${MODE}" in
    quick*|install)
        install_user
        install_virt
        install_edk2_zip
        install_network
    ;;
    test)
        pushd target-vm
        make auto-start QEMU_ARGS="-vnc :0"
        popd
        pushd host-vm
        make setup QEMU_ARGS="-vnc :1"
        popd
    ;;
    user)
        install_user
    ;;
    devel)
        install_devel
    ;;
    devel_ssh)
        install_devel_ssh
    ;;
    env)
        install_env
    ;;
    virt)
        install_virt
    ;;
    net)
        install_network $NEWARGS
    ;;
    router)
        install_router $NEWARGS
    ;;
    edk2)
	install_edk2
    ;;
    edk2_zip)
	install_edk2_zip
    ;;
    *)
    echo "  Invalid argument: $MODE" >&2
    echo "  Try: \"$0 -h\"" >&2
    exit 1
    ;;
esac

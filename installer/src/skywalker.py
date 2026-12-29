"""Tarkin SKU 4101, ChromeOS disk_layout_v3. Addresses in 512-byte sectors."""
MIB = 2048
GIB = 1024 * MIB
KERNEL = 'fe3a2a5d-4f32-41a7-b725-accc3285a309'
ROOT = '3cb8e202-3b7e-47dd-8a3c-7ff2a13cfcec'
DATA = '0fc63daf-8483-4772-8e79-3d69d8477de4'
MINIOS = '09845860-705f-4bb5-b16c-8a8a099caf52'
RWFW = 'cab6e88e-abf3-4102-a07a-d4bb9be3c1d3'
EFI = 'c12a7328-f81f-11d2-ba4b-00a0c93ec93b'
VERSION = '158.0.8127.135'
SIZES = (32, 64)
STATE_START = 17321984
MINIOS_SIZE = 128*MIB
LINUX_SLOT = 15


def linux_bounds(sectors, gib):
    # MiniOS-B stays at the end of the physical eMMC, as on the stock Tarkin.
    # Charge its 128 MiB to the ChromeOS budget, not to the Linux filesystem.
    return gib*GIB-MINIOS_SIZE, (sectors-48-MINIOS_SIZE)//MIB*MIB


def partitions(sectors, linux_start):
    # The first 14 slots follow the observed stock layout. Only STATE changes
    # size. cgpt generates fresh partition GUIDs, including for both A/B pairs.
    return [
        (1, STATE_START, linux_start-STATE_START, DATA, 'STATE', None),
        (2, 405504, 32*MIB, KERNEL, 'KERN-A', None),
        (3, 471040, 4*GIB, ROOT, 'ROOT-A', None),
        (4, 8859648, 32*MIB, KERNEL, 'KERN-B', None),
        (5, 8925184, 4*GIB, ROOT, 'ROOT-B', None),
        (6, 262208, 1, KERNEL, 'KERN-C', None),
        (7, 262209, 1, ROOT, 'ROOT-C', None),
        (8, 266240, 4*MIB, DATA, 'OEM', None),
        (9, 64, MINIOS_SIZE, MINIOS, 'MINIOS-A', None),
        (10, sectors-48-MINIOS_SIZE, MINIOS_SIZE, MINIOS, 'MINIOS-B', None),
        (11, 17313792, 4*MIB, DATA, 'POWERWASH-DATA', None),
        (12, 274432, 64*MIB, EFI, 'EFI-SYSTEM', None),
        (13, 262210, 1, RWFW, 'RWFW-A', None),
        (14, 262211, 1, RWFW, 'RWFW-B', None),
    ]


# From chromeos-install.sh, copy_partition: the recovery kernel (source 2)
# must never be used for internal boot. The signed regular kernel is in 4.
SOURCES = {3: (3, 5), 4: (2, 4), 8: (8,), 9: (9, 10), 12: (12,)}


def archive(index):
    return f'chromeos-{index}.zst'

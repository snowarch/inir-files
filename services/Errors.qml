pragma Singleton
import QtQuick
import Quickshell

// The core's error codes in words.
Singleton {
    function text(code: string): string {
        switch (code) {
        case "missing": return I18n.tr("It no longer exists")
        case "denied": return I18n.tr("Permission denied")
        case "notdir": return I18n.tr("It is not a folder")
        case "exists": return I18n.tr("That name is taken")
        case "notempty": return I18n.tr("The folder is not empty")
        case "readonly": return I18n.tr("The disk is read only")
        case "full": return I18n.tr("The disk is full")
        case "crossdevice": return I18n.tr("It cannot move across disks this way")
        case "badname": return I18n.tr("That name cannot be used")
        case "password": return I18n.tr("The archive needs a password")
        case "noconversion": return I18n.tr("No installed converter supports this format")
        case "conversionfailed": return I18n.tr("Conversion failed; the original was kept")
        case "conversionkept": return I18n.tr("Converted, but the original could not safely be moved to the trash")
        case "noapp": return I18n.tr("No application opens this kind of file")
        case "noterminal": return I18n.tr("No terminal was found")
        case "noinir": return I18n.tr("iNiR is not running")
        case "nolauncher": return I18n.tr("The inir-files launcher was not found")
        case "busy": return I18n.tr("The disk is in use")
        case "intoitself": return I18n.tr("A folder cannot go inside itself")
        case "core": return I18n.tr("The file service stopped; try again")
        case "norg": return I18n.tr("Install ripgrep to search inside files (Arch: sudo pacman -S ripgrep)")
        case "noindex": return I18n.tr("The file index is unavailable. Install plocate and run updatedb.")
        case "indexcontent": return I18n.tr("Indexed search matches names only. Choose a folder or Home to search contents.")
        case "empty": return I18n.tr("The clipboard is empty")
        case "nogio": return I18n.tr("Connecting to servers needs gio and gvfs")
        case "noscheme": return I18n.tr("No installed gvfs backend opens this kind of address")
        case "badaddress": return I18n.tr("Write an address such as sftp://server or smb://server/share")
        case "nofuse": return I18n.tr("It is connected, but gvfsd-fuse is not running, so its files cannot open")
        case "nopkexec": return I18n.tr("Administrator mode needs pkexec (Polkit)")
        case "admin_cancelled": return I18n.tr("Authentication was cancelled")
        case "admin_failed": return I18n.tr("Could not start administrator mode")
        case "admin_inactive": return I18n.tr("Administrator session ended")
        case "localsend_off": return I18n.tr("LocalSend is turned off")
        case "localsend_unreachable": return I18n.tr("No LocalSend device answered at that address")
        case "localsend_nopeer": return I18n.tr("That LocalSend device is no longer available")
        default: return code && code.length > 0 ? code : I18n.tr("Something went wrong")
        }
    }
}

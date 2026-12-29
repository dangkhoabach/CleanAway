import Foundation

/// Where software for Intel is found outside of apps. One more kind of
/// software is one more line here.
struct IntelPlace: Sendable {
    /// Folders under the home folder start with `~`.
    let folders: [String]
    let role: IntelItem.Role
    /// The bundles looked for, by extension. Folders inside a bundle are
    /// not listed.
    var bundles: Set<String> = []
    /// Programs that aren't in a bundle are looked at too.
    var takesFiles = false
    /// How many folders down to look.
    var depth = 0

    /// No place is listed beyond this many entries.
    static let mostEntries = 20_000

    private static func plugins(_ kind: IntelItem.PluginKind, _ folder: String, _ bundles: Set<String>, depth: Int = 0) -> IntelPlace {
        IntelPlace(folders: ["/Library/" + folder, "~/Library/" + folder], role: .plugin(kind), bundles: bundles, depth: depth)
    }

    /// Makers of audio plug-ins put theirs in a folder of their own.
    static let all: [IntelPlace] = [
        plugins(.audioUnit, "Audio/Plug-Ins/Components", ["component"], depth: 2),
        plugins(.vst, "Audio/Plug-Ins/VST", ["vst"], depth: 3),
        plugins(.vst3, "Audio/Plug-Ins/VST3", ["vst3"], depth: 3),
        plugins(.clap, "Audio/Plug-Ins/CLAP", ["clap"], depth: 3),
        plugins(.mas, "Audio/Plug-Ins/MAS", ["bundle", "plugin"], depth: 2),
        // coreaudiod hands drivers for Intel to a helper of macOS that is
        // itself for Intel, so they do load, through Rosetta.
        plugins(.audioDriver, "Audio/Plug-Ins/HAL", ["driver", "plugin"]),
        plugins(.aax, "Application Support/Avid/Audio/Plug-Ins", ["aaxplugin"], depth: 2),
        plugins(.ofx, "OFX/Plugins", ["bundle"], depth: 2),
        plugins(.adobe, "Application Support/Adobe/Plug-Ins", ["plugin", "bundle", "aip"], depth: 5),
        plugins(.adobe, "Application Support/Adobe/Common/Plug-ins", ["plugin", "bundle", "aip"], depth: 5),
        plugins(.quickLook, "QuickLook", ["qlgenerator"]),
        plugins(.spotlight, "Spotlight", ["mdimporter"]),
        plugins(.screenSaver, "Screen Savers", ["saver"]),
        plugins(.preferencePane, "PreferencePanes", ["prefPane"]),
        plugins(.colorPicker, "ColorPickers", ["colorPicker"]),
        plugins(.inputMethod, "Input Methods", ["app", "bundle"]),
        plugins(.camera, "CoreMediaIO/Plug-Ins/DAL", ["plugin"]),
        IntelPlace(folders: ["/Library/Printers", "~/Library/Printers"], role: .printer, bundles: ["app", "plugin", "bundle"],
                   takesFiles: true, depth: 6),
        IntelPlace(folders: ["/Library/Image Capture/Devices"], role: .scanner, bundles: ["app"], depth: 1),
        IntelPlace(folders: ["/Library/Image Capture/TWAIN Data Sources"], role: .scanner, bundles: ["ds"], depth: 1),
        IntelPlace(folders: ["/Library/Extensions"], role: .kernelExtension, bundles: ["kext"]),
        IntelPlace(folders: ["/Library/PrivilegedHelperTools"], role: .backgroundItem, takesFiles: true),
        IntelPlace(folders: ["~/Library/Application Support/Steam/steamapps/common", "/Users/Shared/Epic Games",
                             "~/Library/Application Support/itch/apps"], role: .game, bundles: ["app"], takesFiles: true, depth: 3),
    ]

    static let launchd: [(folder: String, scope: LaunchItem.Scope)] = [
        ("~/Library/LaunchAgents", .userAgent), ("/Library/LaunchAgents", .globalAgent), ("/Library/LaunchDaemons", .globalDaemon),
    ]

    static let toolFolders = ["/usr/local/bin", "/opt/homebrew/bin", "/opt/local/bin", "~/bin", "~/.local/bin"]

    /// Homebrew keeps its packages here on Intel, and in `/opt/homebrew` on
    /// Apple silicon.
    static let intelHomebrew = "/usr/local/Cellar"

    /// Everything that runs in one of these goes through its `program`. A
    /// folder that ends in `*` stands for each folder in it.
    static let runtimes: [(name: String, folders: [String], program: String)] = [
        ("Java", ["/Library/Java/JavaVirtualMachines/*", "~/Library/Java/JavaVirtualMachines/*"], "Contents/Home/bin/java"),
        ("Python", ["~/.pyenv/versions/*"], "bin/python3"),
        ("Conda", ["~/miniconda3", "~/anaconda3", "~/miniforge3", "~/mambaforge", "/opt/miniconda3", "/opt/anaconda3",
                   "~/miniconda3/envs/*", "~/anaconda3/envs/*", "~/miniforge3/envs/*"], "bin/python3"),
        ("Node", ["~/.nvm/versions/node/*"], "bin/node"),
        (".NET", ["/usr/local/share/dotnet/x64"], "dotnet"),
    ]

    /// What runs Windows programs, where the apps that use it keep it.
    static let engines: [(app: String, folder: String)] = [
        ("Whisky", "~/Library/Application Support/com.isaacmarovitz.Whisky/Libraries"),
        ("Heroic", "~/Library/Application Support/heroic/tools"),
        ("PlayOnMac", "~/Library/PlayOnMac/wine"),
    ]
    static let enginePrograms: Set<String> = ["wine", "wine64", "wineserver", "wine-preloader", "wine64-preloader"]
    static let engineDepth = 8
}

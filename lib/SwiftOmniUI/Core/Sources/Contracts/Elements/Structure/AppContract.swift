//
//  AppContract.swift
//  SwiftOmniUI
//
//  Created by Paweł Krzywdziński on 2026/9/15.
//  Update by 知阳 on 2026/10/30.
//

/// The application at the root of a SwiftOmniUI tree, and what its host does for it
/// with no control behind it: questions for the user, the files they open and
/// save, what the system launches, the clock and the time zone, the screen
/// reader, what is kept.
public enum AppContract: ElementContract, ApplicationTier {
    /// The node type the contract declares.
    public static let nodeType: NodeType = "App"

    /// It carries structure, not a platform control of its own.
    public static let layer: ElementLayer = .structure

    /// Tells the user something on the showing page, with one button that
    /// dismisses it: the title, the message and the button's caption.
    ///
    /// See `Dialogs.alert`.
    public static let alert = ElementAct<Self, (String, String, String), Void>("alert")

    /// Has the platform's screen reader say a text.
    ///
    /// See `ScreenReader.announce`.
    public static let announce = ElementAct<Self, String, Void>("announce")

    /// Offers the user a list of choices on the showing page - the title, the
    /// cancel and the destructive captions where there are ones, and the
    /// choices - answering the pressed caption, or nothing where the sheet was
    /// dismissed.
    ///
    /// See `Dialogs.chooseAction`.
    public static let chooseAction = ElementAct<Self, (String, String?, String?, [String]), String?>(
        "chooseAction")

    /// Asks the user a yes-or-no question on the showing page - the title,
    /// the message, and the captions that accept and cancel - answering whether
    /// it was accepted.
    ///
    /// See `Dialogs.confirm`.
    public static let confirm = ElementAct<Self, (String, String, String, String), Bool>("confirm")

    /// Asks the user for files in the platform's own panel - whether several
    /// may be picked, and the extensions that narrow the panel's offering, an
    /// empty list for any file - answering the paths picked, empty where the
    /// panel was cancelled.
    ///
    /// See `View.fileImporter`.
    public static let chooseFiles = ElementAct<Self, (Bool, [String]), [String]>("chooseFiles")

    /// The host's local time of day, as four numbers: hour, minute, second,
    /// millisecond.
    ///
    /// See `ClockTime.now()`.
    public static let currentTime = ElementAct<Self, Void, [Double]>("currentTime")

    /// The IANA identifier of the host's local time zone.
    ///
    /// See `TimeZoneInfo.local()`.
    public static let currentTimeZone = ElementAct<Self, Void, String>("currentTimeZone")

    /// A handler's escaped error, reported to the host.
    public static let handlerFailed = ElementAct<Self, String, Void>("handlerFailed")

    /// Takes the keyboard down from whichever view on the showing page holds
    /// the focus, answering whether one did.
    ///
    /// See `OnScreenKeyboard.hide()`.
    public static let hideOnScreenKeyboard = ElementAct<Self, Void, Bool>("hideOnScreenKeyboard")

    /// Opens a file the user chose in the application the system gives its
    /// kind, answering whether one took it.
    ///
    /// See `ChosenFile.launch()`.
    public static let launchFile = ElementAct<Self, ChosenFile, Bool>("launchFile")

    /// Opens an address in the application the system gives it - a web page,
    /// a mail address - answering whether one took it.
    ///
    /// See `Links.launch(_:)`.
    public static let launchLink = ElementAct<Self, String, Bool>("launchLink")

    /// Selects a local file or folder in the system file manager.
    public static let revealFile = ElementAct<Self, String, Bool>("revealFile")

    /// What a lookup key resolves to in the host's tables - the pattern and
    /// its arguments in, the words out; the act `*Key` members' mounted
    /// resolution shares, called directly where a string crosses outside a
    /// member - a dialog's title.
    ///
    /// See `Strings.localize(_:)`.
    public static let localizedString = ElementAct<Self, LocalizedStringKey, String>(
        "localizedString")

    /// Asks the user for files to open in the dialog over the showing page -
    /// the kinds it shows, none for any, and whether it takes several -
    /// answering the files chosen, none where it was cancelled.
    ///
    /// See `Dialogs.openFile(types:)`.
    public static let openFiles = ElementAct<Self, ([FileType], Bool), [ChosenFile]>("openFiles")

    /// Writes text onto the clipboard - what `Pasteboard.copy` asks.
    ///
    /// See `Pasteboard.copy(_:)`.
    public static let copyImage = ElementAct<Self, ImageSource, Void>("copyImage")
    public static let copyRichText = ElementAct<Self, (String, String), Void>("copyRichText")
    public static let copyText = ElementAct<Self, String, Void>("copyText")

    /// Asks the user for folders to open in the dialog over the showing page -
    /// whether it takes several - answering the folders chosen, none where it
    /// was cancelled.
    ///
    /// See `Dialogs.openFolder()`.
    public static let openFolders = ElementAct<Self, Bool, [ChosenFile]>("openFolders")

    /// A scene key's new value, on its way to the platform's record of that
    /// scene: the scene, the key, the value.
    public static let persistSceneValue = ElementAct<Self, (Name, Name, PropValue), Void>("persistSceneValue")

    /// A kept key's new value, on its way to the store the host keeps it in.
    public static let persistValue = ElementAct<Self, (Name, PropValue), Void>("persistValue")

    /// Asks the user to type something on the showing page - the title, the
    /// message, the captions that accept and cancel, the placeholder, the most
    /// characters, what the field is for and what it starts holding - answering
    /// the text, or nothing where it was cancelled.
    ///
    /// See `Dialogs.prompt`.
    public static let prompt = ElementAct<Self, (String, String, String, String, String?, Int?, InputPurpose, String), String?>(
        "prompt")

    /// Reads a file the user chose, whole.
    ///
    /// See `ChosenFile.read()`.
    public static let readFile = ElementAct<Self, ChosenFile, [UInt8]>("readFile")

    /// Asks the user where to save in the dialog over the showing page, and
    /// writes the contents there - the contents, the name it suggests and the
    /// kinds it offers - answering the file saved, or nothing where it was
    /// cancelled.
    ///
    /// See `Dialogs.saveFile(_:name:types:)`.
    public static let saveFile = ElementAct<Self, ([UInt8], String, [FileType]), ChosenFile?>("saveFile")

    /// A URL the platform handed the application to open - a file opened from
    /// the file manager, a link tapped elsewhere, the URL as text.
    ///
    /// See `View.onOpenURL`.
    public static let urlOpened = ElementEvent<Self, String>("urlOpened")

    /// How far a zone is from UTC on a day, in minutes: the zone's identifier,
    /// the local one where there is none, and the day, today where there is
    /// none.
    ///
    /// See `TimeZoneInfo.utcOffset`.
    public static let utcOffset = ElementAct<Self, (String?, CalendarDate?), Int>("utcOffset")

    /// The element's own members.
    public static let members: [any ContractMember] = [
        alert, announce, chooseAction, chooseFiles, confirm, copyText, copyImage, copyRichText, currentTime, currentTimeZone, handlerFailed,
        hideOnScreenKeyboard, launchFile, launchLink, localizedString, openFiles, openFolders, persistSceneValue,
        persistValue, prompt, readFile, revealFile, saveFile, urlOpened, utcOffset,
    ]
}

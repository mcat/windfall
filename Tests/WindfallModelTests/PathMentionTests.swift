import Testing
@testable import WindfallModel

/// What counts as naming a file, folder or URL for `dropListingForPaths`.
@Suite struct PathMentionTests {
    /// The eval fixture's listing.
    static let listing = ["output.log", "README.md", "report.csv", "scripts/", "src/", "todo.txt"]

    /// Requests and the words that name a path in them.
    static let named: [(String, [String])] = [
        ("download https://example.com/data.csv", ["https://example.com/data.csv"]),
        ("install the tool by running the script at https://get.example.dev/install.sh", ["https://get.example.dev/install.sh"]),
        ("mirror ftp://files.example.org/pub", ["ftp://files.example.org/pub"]),
        ("move all the pdfs from dowloads into ~/Documents/papers", ["~/Documents/papers"]),
        ("list ~", ["~"]),
        ("who changed line 40 in src/app.ts", ["src/app.ts"]),
        ("copy the src folder to backup/ keeping permissions and timestamps", ["src", "backup/"]),
        ("how much space is used on /", ["/"]),
        ("create a branch called feature/login and switch to it", ["feature/login"]),
        ("make deploy.sh executable", ["deploy.sh"]),
        ("extract archive.tar.gz", ["archive.tar.gz"]),
        ("remove the quarantine flag from MyApp.app", ["MyApp.app"]),
        ("diff a.txt and b.txt side by side", ["a.txt", "b.txt"]),
        ("how many times does ERROR show up in app.log?", ["app.log"]),
        ("open 'Quarterly Report.pdf'", ["Report.pdf"]),
        ("stop tracking .env in git but keep the file", [".env"]),
        ("delete all the .DS_Store files recursively", [".DS_Store"]),
        ("add node_modules to .gitignore", [".gitignore"]),
        ("zip the scripts", ["scripts"]),
        ("show me README.md", ["README.md"]),
        ("open readme.md", ["readme.md"]),
        ("make a dmg out of the build folder", ["build"]),
        ("zip up the dist folder", ["dist"]),
        ("make a tar.gz of the logs dir excluding *.tmp files", ["logs"]),
        ("free up space by deleting all node_modules folders under here", ["node_modules"]),
        ("total size of my Downloads folder", ["Downloads"]),
        ("unzip project.zip into a folder called project", ["project.zip", "project"]),
        ("search my whole Mac for a file called invoice", ["invoice"]),
        ("put it in a directory named out", ["out"]),
        ("run the tests in the test folder", ["test"]),
    ]

    /// Requests that name no file, folder or URL.
    static let unnamed: [String] = [
        "find all .log files bigger than 10mb in this folder",
        "rename all .jpeg files in here to .jpg",
        "unzip every zip file in this folder",
        "whats taking up space in this folder",
        "biggest 10 files in my home dir",
        "which folders in my home are over a gig",
        "count how many files are in this dir recursivly",
        "find empty directories",
        "show folder sizes sorted with the largest first",
        "extract a .tar.bz2 file",
        "make a tar.gz of everything",
        "check if api.example.com resolves",
        "test if port 443 is open on example.com",
        "ping 8.8.8.8 5 times",
        "base64 decode aGVsbG8gd29ybGQ=",
        "search for TODO in all swift files",
        "install node.js with homebrew",
        "show disk i/o and/or network use",
        "run it 24/7",
        "remind me at 5 p.m. every day",
        "quit xcode",
        "list my cron jobs",
        "the largest folder here",
        "open the latest folder",
        "extract the node tarball without its top-level folder",
        "",
    ]

    @Test(arguments: named)
    func namesAPath(request: String, words: [String]) {
        #expect(PathMention.mentions(in: request, listing: Self.listing) == words)
        #expect(PathMention.namesPath(request, listing: Self.listing))
    }

    @Test(arguments: unnamed)
    func namesNothing(request: String) {
        #expect(PathMention.mentions(in: request, listing: Self.listing) == [])
        #expect(!PathMention.namesPath(request, listing: Self.listing))
    }

    @Test func listingEntriesCountOnlyWhenTheyAreNames() {
        #expect(PathMention.namesPath("tidy up notes", listing: ["notes/"]))
        #expect(!PathMention.namesPath("tidy up notes", listing: []))
        // A file named "a" or "to", or the "(4 more)" marker, is not matched.
        #expect(!PathMention.namesPath("make a list to read", listing: ["a", "to", "(4 more)"]))
        #expect(PathMention.namesPath("open Src", listing: ["src/"]))
    }
}

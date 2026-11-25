package httpapi

// Limits of a folder (D24), the `folder` kind of POST /v1/sync. The `id` and
// the colour follow the smart list rules (validSmartListID, smartListColours).
const (
	maxFolderNameRunes  = 40
	maxSmartListFolders = 50 // folder ids in the `folders` filter of a smart list definition
)

// folderIcons are the icon tokens of a folder.
var folderIcons = map[string]bool{
	"folder": true, "star": true, "heart": true, "news": true, "tech": true,
	"sports": true, "music": true, "kids": true, "learn": true, "comedy": true,
}

// validFolderName has the text rules of a smart list name, with its own limit:
// 1 to 40 characters (not bytes) of valid UTF-8 without control characters.
func validFolderName(s string) bool { return validPlainText(s, maxFolderNameRunes) }

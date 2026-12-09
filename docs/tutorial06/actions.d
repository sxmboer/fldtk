import fl;
import std.path : baseName;
import notepad;

string fileName;   // the file being edited, empty for a new text
bool changed;      // true when the text has changes that aren't saved

void setChanged(bool c)
{
    changed = c;
    updateTitle();
}

void updateTitle()
{
    string name = fileName.length ? baseName(fileName) : "Untitled";
    window.label = (changed ? "*" : "") ~ name ~ " - Notepad";
}

// Asks what to do with unsaved changes. Returns false if the user cancels.
bool okToDiscard()
{
    if (!changed)
        return true;
    int answer = choice("The text has unsaved changes.", "Cancel", "Save", "Don't Save");
    if (answer == 1)
        return saveFile();
    return answer == 2;
}

// ---- File menu ------------------------------------------------------------

void newFile()
{
    if (!okToDiscard())
        return;
    editor.buffer.text("");
    fileName = "";
    setChanged(false);
}

void openFile()
{
    if (!okToDiscard())
        return;
    string name = fileChooser("Open", "*", null);
    if (name is null)
        return;
    if (editor.buffer.loadfile(name) != 0)
    {
        alert("Can't open " ~ name);
        return;
    }
    fileName = name;
    setChanged(false);
}

bool saveFile()
{
    if (fileName.length == 0)
        return saveFileAs();
    if (editor.buffer.savefile(fileName) != 0)
    {
        alert("Can't save " ~ fileName);
        return false;
    }
    setChanged(false);
    return true;
}

bool saveFileAs()
{
    string name = fileChooser("Save As", "*", fileName);
    if (name is null)
        return false;
    fileName = name;
    return saveFile();
}

void quit()
{
    if (okToDiscard())
        window.hide();
}

// ---- Edit menu ------------------------------------------------------------

void editUndo()  { TextEditor.kfUndo(0, editor); }
void editCut()   { TextEditor.kfCut(0, editor); }
void editCopy()  { TextEditor.kfCopy(0, editor); }
void editPaste() { TextEditor.kfPaste(0, editor); }

// ---- View menu ------------------------------------------------------------

// The item just picked in the menu bar is on (ticked).
bool pickedIsOn()
{
    return menubar.mvalue.value != 0;
}

/*
 * The top-level `Function {}` node from a `.fl` file. Two shapes: the
 * anonymous function, which becomes `main()` (`Function {} {open} {
 * ...window... }`), and a named function (`Function {buttonCB(Button b)}
 * {...} { code {...} {} }`), which becomes an ordinary D function.
 * `instanceName` (see `Node`/`fluid.project_reader.Reader.parseNode()`)
 * holds the function's D signature; `instanceName.length == 0` is how
 * `code_writer.d` tells the two shapes apart (see its `generate()`, and
 * `functionName()` for taking the name out of the signature). Ported
 * from FLTK's `Function_Node` (`fluid/nodes/Function_Node.h`/`.cxx`).
 */
module fluid.function_node;

import fluid.node;
import fluid.project_reader : Reader;

class FunctionNode : Node
{
    /// `.fl` property `attributes`: D attributes written before the
    /// return type, such as `override`, `static` or `@safe`.
    string attributes;

    string returnType;

    /// `.fl` flags `private`/`protected` (public, the default, writes
    /// nothing). In a class: the method's protection attribute. Outside
    /// one: `private` makes the function module-private; `protected`
    /// means the same as public there.
    Access access = Access.public_;

    /// The `.fl` flag `C` of older files, C linkage; `Reader.readProject()`
    /// turns it into `extern (C)` in `attributes` once the whole tree is
    /// read.
    package bool cLinkage;

    override bool canHaveChildren() const { return true; }

    override bool readProperty(Reader r, string name)
    {
        switch (name)
        {
        case "return_type":
            returnType = r.readValue();
            return true;
        case "attributes":
            attributes = r.readValue();
            return true;
        case "private":
            // A bare flag, like "open"/"selected" -- consumes no value.
            // Without this case, the reader's tolerant-of-unknown-
            // properties fallback (readProperty() returns false ->
            // parseNode() defensively calls readValue()) would eat the
            // *next* property's name token instead (e.g. "return_type"),
            // silently corrupting the rest of this Function's property
            // list. Confirmed against radio.fl's button_cb Function,
            // which writes "open private return_type void" on one line.
            access = Access.private_;
            return true;
        case "protected":
            access = Access.protected_;
            return true;
        case "C":
            cLinkage = true;
            return true;
        default:
            return super.readProperty(r, name);
        }
    }
}

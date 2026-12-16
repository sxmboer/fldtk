#!/usr/bin/env rdmd
/*
 * buildchecks.d [--force|-f] [name...]
 *
 * Builds the macOS backend's check programs: every configuration of the
 * `macos-checks` subpackage (source/macos-checks/dub.sdl), each into
 * build/check_<name>, through `dub build :macos-checks --config=<name>`.
 * See docs/MACOS_PORT.md's "Checks" for what each program checks and
 * how to run it.
 *
 * Run: rdmd buildchecks.d                  # every check
 *      rdmd buildchecks.d printing pen     # only these
 *      rdmd buildchecks.d --force          # rebuild even what is up to date
 *      DC=ldc2 rdmd buildchecks.d ...      # the compiler, ldc2 by default
 *
 * macOS only, and with LDC: the macOS backend is built with LDC (see the
 * macos-default configuration in dub.sdl), and dub would otherwise build
 * the library with its own default compiler, dmd, replacing libfldtk.a.
 * `DC` names another LDC; dmd and GDC are refused.
 *
 * The list of checks is read from source/macos-checks/dub.sdl, so a check
 * added there is built here too. dub decides what is out of date; the
 * library is built first, once, so that a library that doesn't build is
 * reported as such rather than as twenty failed checks.
 *
 * Works from any cwd -- every path is resolved from this script's own
 * location, not $PWD.
 */
module buildchecks;

import std.algorithm : canFind, filter, map, startsWith;
import std.array : array, join;
import std.file : readText;
import std.path : baseName, buildPath, dirName, buildNormalizedPath;
import std.conv : to;
import std.process : Config, environment, execute;
import std.regex : matchAll, regex, replaceAll;
import std.stdio : stderr, writefln, writeln;
import std.string : lineSplitter, strip;

/// The configurations of source/macos-checks/dub.sdl, in its order.
string[] checkNames(string repoRoot)
{
    string sdl = readText(buildPath(repoRoot, "source", "macos-checks", "dub.sdl"));
    return sdl.matchAll(regex(`(?m)^configuration "(\w+)"`)).map!(m => m[1].idup).array;
}

/// The lines of a dub build's output that say why it failed: the
/// compiler's and the linker's errors, without dub's own progress lines,
/// its colors, or its complaints about unrelated packages in dub's cache
/// ("Invalid recipe for local package", printed on every run when one is
/// there).
string[] errorLines(string output)
{
    auto ansi = regex(`\x1b\[[0-9;]*m`);
    return output.lineSplitter
        .map!(l => l.replaceAll(ansi, "").strip.idup)
        .filter!(l => l.canFind("Error") || l.canFind("error:") || l.startsWith("Undefined symbols"))
        .filter!(l => !l.canFind("Invalid recipe for local package"))
        .array;
}

int main(string[] args)
{
    version (OSX) {} else
    {
        stderr.writeln("buildchecks: the checks are for the macOS backend; run this on macOS");
        return 1;
    }

    string repoRoot = dirName(buildNormalizedPath(__FILE_FULL_PATH__));
    bool force = args.canFind("--force") || args.canFind("-f");
    string[] wanted = args[1 .. $].filter!(a => !a.startsWith("-")).array;

    string dc = environment.get("DC", "ldc2");
    string dcName = baseName(dc);
    if (!dcName.canFind("ldc") && !dcName.canFind("ldmd"))
    {
        stderr.writeln("buildchecks: the macOS backend builds with LDC; DC is ", dc);
        return 1;
    }

    string[] all = checkNames(repoRoot);
    foreach (name; wanted)
        if (!all.canFind(name))
        {
            stderr.writeln("buildchecks: no check named ", name, "; the checks are: ", all.join(" "));
            return 1;
        }
    string[] names = wanted.length ? wanted : all;
    string[] forceFlag = force ? ["--force"] : [];

    writeln("buildchecks: building libfldtk with ", dcName, "...");
    auto lib = execute(["dub", "build", "--compiler=" ~ dc] ~ forceFlag, null, Config.none, size_t.max, repoRoot);
    if (lib.status != 0)
    {
        stderr.writeln("buildchecks: the library didn't build:");
        foreach (l; errorLines(lib.output)) stderr.writeln("  ", l);
        return 1;
    }

    int built, upToDate;
    string[] failures;
    foreach (name; names)
    {
        auto r = execute(["dub", "build", ":macos-checks", "--compiler=" ~ dc, "--config=" ~ name] ~ forceFlag,
            null, Config.none, size_t.max, repoRoot);
        if (r.status == 0)
        {
            // dub says "... is up to date." when it had nothing to do
            bool fresh = r.output.canFind("macos-checks") && r.output.canFind("[" ~ name ~ "] is up to date");
            writefln("%-24s %s", name, fresh ? "up to date" : "ok");
            if (fresh) upToDate++;
            else built++;
        }
        else
        {
            string[] errors = errorLines(r.output);
            writefln("%-24s FAILED  %s", name, errors.length ? errors[0] : "dub exited with " ~ r.status.to!string);
            failures ~= name ~ (errors.length ? ":\n    " ~ errors.join("\n    ") : "");
        }
    }

    writeln();
    writefln("buildchecks: %d built, %d up to date, %d failed (of %d)", built, upToDate, failures.length, names.length);
    if (failures.length)
    {
        writeln("Failures:");
        foreach (f; failures) writeln("  " ~ f);
        return 1;
    }
    writeln("Run one from this folder with build/check_<name>, or `dub run :macos-checks --compiler=ldc2 --config=<name>`.");
    return 0;
}


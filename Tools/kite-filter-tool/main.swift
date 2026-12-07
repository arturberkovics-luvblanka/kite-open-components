// kite-filter-tool: converts ad-blocking filter lists with AdGuard's SafariConverterLib.
//
// Copyright (C) 2026 Artur Berkovics
//
// This program is free software: you can redistribute it and/or modify it under the
// terms of the GNU General Public License as published by the Free Software Foundation,
// version 3 of the License (GPL-3.0-only).
//
// This program is distributed in the hope that it will be useful, but WITHOUT ANY
// WARRANTY; without even the implied warranty of MERCHANTABILITY or FITNESS FOR A
// PARTICULAR PURPOSE. See the GNU General Public License for more details.
//
// You should have received a copy of the GNU General Public License along with this
// program (LICENSE next to this file). If not, see <https://www.gnu.org/licenses/>.
//
// SPDX-License-Identifier: GPL-3.0-only
//
// Kite (the browser) runs this program as a separate process and talks to it only
// through the data formats below. It links nothing of Kite and Kite links nothing of it.
//
// USAGE
//
//   kite-filter-tool convert          [--psl <dir>]   < jobs        > results
//   kite-filter-tool export-advanced  [--psl <dir>]   < rule lines  > NDJSON
//   kite-filter-tool version
//
// --psl: the folder with the Public Suffix List tries (common.bin, negated.bin,
// asterisk.bin; swift-psl's data). Default: ../Resources/Blocker/psl next to this
// executable (its place in Kite.app/Contents/Helpers), else ./psl beside it.
//
// convert — AdBlock / AdGuard / uBlock syntax → WebKit content-blocker JSON
//
//   Input: one or more jobs, back to back. A job is one line of JSON options
//     {"bytes": <n>, "advanced": <bool>, "genericCosmetics": <bool>, "maxRules": <int or null>}
//   followed by exactly <n> bytes of rule text, one rule per line ("\n"; no trailing
//   newline needed). `advanced`: also return the rules WebKit cannot run (scriptlets,
//   extended CSS, CSS injection, JS). `genericCosmetics`: return generic element hiding
//   selectors and their exceptions apart instead of WebKit's global stylesheet.
//   `maxRules`: the most WebKit rules to emit (null: the library's limit for Safari 26).
//
//   Output: per job, in order, one line of JSON
//     {"sourceRules": n, "safariRules": n, "advancedRules": n, "discardedSafariRules": n,
//      "errors": n, "sections": [["safari", bytes], ["advanced", bytes],
//                                ["genericSelectors", bytes], ["genericExceptions", bytes]]}
//   followed by the sections' bytes in that order: the WebKit rule list (a JSON array),
//   the advanced rules (rule text, one per line), the generic selectors (one per line)
//   and their exceptions (a WebKit rule list, JSON). An empty section has 0 bytes.
//
// export-advanced — advanced rules → plain data (NDJSON)
//
//   Input: rule text, one rule per line (normally the `advanced` section of `convert`).
//   Output: a header line
//     {"format": "kite-advanced-rules", "version": 1, "rules": n, "skipped": n}
//   then one JSON object per rule, in the library's order (after `$badfilter` and
//   cosmetic exception rules like `#@#` / `#@%#` were applied: an exception either
//   removes its rule or adds its sites to the rule's `restrictedDomains`):
//
//     kind               "element-hiding" (`##` / `#?#`: a selector to hide),
//                        "css-injection"  (`#$#` / `#$?#`: selector + declarations),
//                        "script"         (`#%#`: JavaScript),
//                        "scriptlet"      (`#%#//scriptlet(...)`),
//                        "exception"      (`@@` network rule that switches cosmetics off)
//     extendedCss        true for `#?#` / `#$?#` rules (needs the ExtendedCss engine)
//     content            the rule's body (selector, CSS, JS or the scriptlet call)
//     scriptlet          {"name": ..., "args": [...]} for "scriptlet" (absent: the call
//                        could not be parsed and the rule never runs)
//     permittedDomains   sites the rule is limited to (a host, or `name.*` for any
//                        public suffix); empty/absent = every site
//     restrictedDomains  sites the rule never applies to
//     pathRegex          (`[$path=...]`) regular expression tested on path + "?" + query
//     urlPattern, urlRegex  ("exception") the rule's URL pattern and its regular
//                        expression, tested on the whole page URL
//     thirdParty, subdocument  ("exception") the request must (true) / must not (false)
//                        be third-party / a frame; absent = either
//     important          ("exception") `$important`
//     disables           ("exception") what it switches off on matching pages:
//                        "css" ($elemhide), "generic-css" ($generichide), "specific-css"
//                        ($specifichide), "scripts" ($jsinject); $document = css + scripts
//
// Exit status: 0 on success; 64 for bad usage or input; 70 for anything else. Messages
// go to stderr; stdout carries only the data above.

import ContentBlockerConverter
import FilterEngine
import Foundation
import PublicSuffixList

let toolVersion = "1"

// Anything the libraries print (debug logging) must not reach the data on stdout: keep the
// real stdout for the output and point file descriptor 1 at stderr.
let output = FileHandle(fileDescriptor: dup(STDOUT_FILENO), closeOnDealloc: true)
dup2(STDERR_FILENO, STDOUT_FILENO)

func fail(_ message: String, status: Int32 = 70) -> Never {
    FileHandle.standardError.write(Data("kite-filter-tool: \(message)\n".utf8))
    exit(status)
}

func write(_ data: Data) {
    do { try output.write(contentsOf: data) } catch { fail("cannot write output: \(error)") }
}

func jsonLine(_ object: Any) -> Data {
    guard var data = try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys, .withoutEscapingSlashes]) else {
        fail("cannot encode output")
    }
    data.append(0x0A)
    return data
}

let arguments = CommandLine.arguments
guard arguments.count >= 2 else { fail("usage: kite-filter-tool convert|export-advanced|version [--psl <dir>]", status: 64) }
let command = arguments[1]

if command == "version" || command == "--version" {
    write(Data("kite-filter-tool \(toolVersion) (SafariConverterLib \(ContentBlockerConverterVersion.library))\n".utf8))
    exit(0)
}

// MARK: - Public Suffix List

func option(_ name: String) -> String? {
    guard let index = arguments.firstIndex(of: name), index + 1 < arguments.count else { return nil }
    return arguments[index + 1]
}

let executable = URL(fileURLWithPath: arguments[0]).resolvingSymlinksInPath().deletingLastPathComponent()
let pslCandidates = [option("--psl").map { URL(fileURLWithPath: $0, isDirectory: true) },
                     executable.appendingPathComponent("../Resources/Blocker/psl", isDirectory: true).standardizedFileURL,
                     executable.appendingPathComponent("psl", isDirectory: true)].compactMap { $0 }
if let psl = pslCandidates.first(where: { folder in
    ["common", "negated", "asterisk"].allSatisfy { FileManager.default.fileExists(atPath: folder.appendingPathComponent($0 + ".bin").path) }
}) {
    PublicSuffixList.resourceDirectory = psl
} else {
    // Most rules never need it; one that does (a `name.*` site) stops the program.
    FileHandle.standardError.write(Data("kite-filter-tool: warning: no Public Suffix List data (--psl <dir>)\n".utf8))
}

// MARK: - Input

let input = FileHandle.standardInput.readDataToEndOfFile()

func lines(_ data: Data) -> [String] {
    data.isEmpty ? [] : String(decoding: data, as: UTF8.self).components(separatedBy: "\n")
}

// MARK: - convert

func convert() {
    var position = input.startIndex
    while position < input.endIndex {
        guard let newline = input[position...].firstIndex(of: 0x0A),
              let options = try? JSONSerialization.jsonObject(with: input[position..<newline]) as? [String: Any],
              let bytes = options["bytes"] as? Int, bytes >= 0, newline + 1 + bytes <= input.endIndex else {
            fail("bad job header", status: 64)
        }
        let start = newline + 1
        let rules = lines(input[start..<(start + bytes)])
        position = start + bytes
        let result = ContentBlockerConverter().convertArray(
            rules: rules, safariVersion: .safari26,
            advancedBlocking: options["advanced"] as? Bool ?? false,
            maxRules: options["maxRules"] as? Int,
            exportGenericCosmetics: options["genericCosmetics"] as? Bool ?? false)
        let sections: [(String, Data)] = [
            ("safari", Data(result.safariRulesJSON.utf8)),
            ("advanced", Data((result.advancedRulesText ?? "").utf8)),
            ("genericSelectors", Data(result.genericSelectors.joined(separator: "\n").utf8)),
            ("genericExceptions", Data((result.genericExceptionsJSON ?? "").utf8)),
        ]
        write(jsonLine([
            "sourceRules": result.sourceRulesCount, "safariRules": result.safariRulesCount,
            "advancedRules": result.advancedRulesCount, "discardedSafariRules": result.discardedSafariRules,
            "errors": result.errorsCount, "sections": sections.map { [$0.0, $0.1.count] as [Any] },
        ]))
        for (_, data) in sections { write(data) }
    }
}

// MARK: - export-advanced

func exportAdvanced() {
    var rules = RuleFactory.createRules(lines: lines(input), for: .safari26)
    rules = RuleFactory.filterOutExceptions(from: rules, version: .safari26)
    var records: [Data] = []
    var skipped = 0
    for rule in rules {
        guard let filter = try? FilterRule(from: rule) else { skipped += 1; continue }
        var record: [String: Any] = [:]
        let action = filter.action
        if !action.isDisjoint(with: .network) {
            record["kind"] = "exception"
            var disables: [String] = []
            if action.contains(.disableCSS) { disables.append("css") }
            if action.contains(.disableGenericCSS) { disables.append("generic-css") }
            if action.contains(.disableSpecificCSS) { disables.append("specific-css") }
            if action.contains(.disableScript) { disables.append("scripts") }
            record["disables"] = disables
            record["urlPattern"] = filter.urlPattern
            if let regex = filter.urlRegex { record["urlRegex"] = regex }
            if let thirdParty = filter.thirdParty { record["thirdParty"] = thirdParty }
            if let subdocument = filter.subdocument { record["subdocument"] = subdocument }
            if filter.priority == FilterRule.PRIORITY_IMPORTANT { record["important"] = true }
        } else {
            guard let content = filter.cosmeticContent else { skipped += 1; continue }
            if action.contains(.cssDisplayNone) {
                record["kind"] = "element-hiding"
            } else if action.contains(.cssInject) {
                record["kind"] = "css-injection"
            } else if action.contains(.scriptlet) {
                record["kind"] = "scriptlet"
                if let call = try? ScriptletParser.parse(cosmeticRuleContent: content) {
                    record["scriptlet"] = ["name": call.name, "args": call.args] as [String: Any]
                }
            } else if action.contains(.scriptInject) {
                record["kind"] = "script"
            } else {
                skipped += 1
                continue
            }
            if action.contains(.extendedCSS) { record["extendedCss"] = true }
            record["content"] = content
            if let path = filter.pathRegex { record["pathRegex"] = path }
        }
        if !filter.permittedDomains.isEmpty { record["permittedDomains"] = filter.permittedDomains }
        if !filter.restrictedDomains.isEmpty { record["restrictedDomains"] = filter.restrictedDomains }
        records.append(jsonLine(record))
    }
    write(jsonLine(["format": "kite-advanced-rules", "version": 1, "rules": records.count, "skipped": skipped] as [String: Any]))
    var chunk = Data()
    for record in records {
        chunk.append(record)
        if chunk.count > 1 << 20 { write(chunk); chunk.removeAll(keepingCapacity: true) }
    }
    write(chunk)
}

switch command {
case "convert": convert()
case "export-advanced": exportAdvanced()
default: fail("unknown command \(command)", status: 64)
}
exit(0)

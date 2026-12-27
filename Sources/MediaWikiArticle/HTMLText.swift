// SPDX-License-Identifier: Apache-2.0
import SwiftHTML

/// The readable text of a short piece of HTML, such as the name of an author with a link.
package func plainText(ofHTML html: String) -> String? {
    guard let text = try? HTMLDocument.parseFragment(html).body?.text() else { return nil }
    return text.isEmpty ? nil : text
}

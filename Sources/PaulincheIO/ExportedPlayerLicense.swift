/// The license of player code that ends up inside exported programs. The
/// application is GPL; what it writes into a user's program is MIT, so music
/// exported with it stays its author's to license.
enum ExportedPlayerLicense {
    /// The notice as assembler comment lines, without a trailing newline.
    static let assemblyHeader: String = text
        .split(separator: "\n", omittingEmptySubsequences: false)
        .map { $0.isEmpty ? ";" : "; \($0)" }
        .joined(separator: "\n")

    private static let text = """
        This file is part of an exported program. Unlike the application that
        wrote it, it is under the MIT license below.

        SPDX-License-Identifier: MIT
        Copyright (c) 2026 Dr. Michael Lauer

        Permission is hereby granted, free of charge, to any person obtaining a copy
        of this software and associated documentation files (the "Software"), to deal
        in the Software without restriction, including without limitation the rights
        to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
        copies of the Software, and to permit persons to whom the Software is
        furnished to do so, subject to the following conditions:

        The above copyright notice and this permission notice shall be included in all
        copies or substantial portions of the Software.

        THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
        IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
        FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
        AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
        LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
        OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
        SOFTWARE.
        """
}

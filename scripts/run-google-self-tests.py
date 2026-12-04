#!/usr/bin/env python3
"""Execute the same pure Swift Google test cases without XCTest/Testing runtimes.

Some Apple Command Line Tools installations lack a complete swift-test runtime.
Only this deliberately small suite's @Suite/@Test/#expect syntax is supported;
unknown attributes or additional test shapes are rejected, never silently skipped.
The original file remains a normal Swift Testing suite for full Xcode installs.
"""
import re
import subprocess
import sys
from pathlib import Path

root = Path(__file__).resolve().parent.parent
source = (root / 'Tests/XiaomiRemoteBridgeMacTests/ChromecastTests.swift').read_text()
names = re.findall(r'@Test func (\w+)\(\)', source)
assert names and len(names) == source.count('@Test'), 'Unsupported Google test declaration'
source = source.replace('import Testing\n', '').replace('@testable import XiaomiRemoteBridgeMac\n', '')
source = re.sub(r'^@Suite\([^\n]*\)\n', '', source, flags=re.M)
source = source.replace('@Test ', '').replace('#expect(', 'check(')
assert '@Test' not in source and '@Suite' not in source and '#expect' not in source
output = root / '.build/google-self-test'
output.mkdir(parents=True, exist_ok=True)
main = output / 'main.swift'
main.write_text('''import Foundation
var passed = 0
var failed = 0
func check(_ value: @autoclosure () -> Bool, line: Int = #line) {
    if value() { passed += 1 }
    else { failed += 1; print("FAIL Google assertion at generated line \\(line)") }
}
''' + source + '\nlet suite = ChromecastTests()\n' +
    '\n'.join(f'suite.{name}()' for name in names) +
    '\nprint("GOOGLE RESULT cases=' + str(len(names)) + ' passed=\\(passed) failed=\\(failed)")\nif failed > 0 { exit(1) }\n')
swift = root / 'Sources/XiaomiRemoteBridgeMac'
subprocess.run(['swiftc', '-sdk', sys.argv[1], str(swift / 'ATVVProtocol.swift'),
                str(swift / 'RemoteButtons.swift'), str(swift / 'ChromecastProtocol.swift'),
                str(swift / 'VoiceTrigger.swift'), str(swift / 'KeyboardInjector.swift'),
                str(main), '-o', str(output / 'GoogleSelfTest')], check=True)
subprocess.run([str(output / 'GoogleSelfTest')], check=True)

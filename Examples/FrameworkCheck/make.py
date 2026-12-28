#!/usr/bin/env python3
"""Makes test apps that together use every framework in frameworks.txt, to find the ones PocketBuild can't handle.

IOKit is left out: PocketBuild 0.5 refuses to try it, because Apple gives it no module on iPhone.

Usage: make.py <output folder>
"""
import pathlib, sys
here = pathlib.Path(__file__).parent
size = 40
names = (here / "frameworks.txt").read_text().split()
project = (here.parent / "MacroCheck/MacroCheck.xcodeproj/project.pbxproj").read_text()
groups = [names[i:i + size] for i in range(0, len(names), size)]
for number, group in enumerate(groups, 1):
    app = f"Frameworks{number}"
    folder = pathlib.Path(sys.argv[1]) / app
    (folder / app).mkdir(parents=True)
    (folder / f"{app}.xcodeproj").mkdir()
    (folder / f"{app}.xcodeproj/project.pbxproj").write_text(
        project.replace("MacroCheck", app).replace("macrocheck", app.lower()).replace("Macro Check", f"Frameworks {number}").replace("TARGET = 17.0", "TARGET = 26.0"))
    for name in group:
        # SwiftUI too, because some parts of a framework only appear when it's used with SwiftUI.
        (folder / app / f"Use{name}.swift").write_text(
            f"import SwiftUI\n#if canImport({name})\nimport {name}\nlet has{name} = true\n#else\nlet has{name} = false\n#endif\n")
    rows = "\n".join(f'    ("{name}", has{name}),' for name in group)
    (folder / app / f"{app}App.swift").write_text(f'''import SwiftUI

let frameworks: [(name: String, found: Bool)] = [
{rows}
]

@main
struct {app}App: App {{
    var body: some Scene {{
        WindowGroup {{
            List {{
                Section("Built with \\(frameworks.filter(\\.found).count) of \\(frameworks.count) frameworks") {{
                    ForEach(frameworks, id: \\.name) {{ item in
                        Label(item.name, systemImage: item.found ? "checkmark.circle.fill" : "questionmark.circle")
                            .foregroundStyle(item.found ? .green : .orange)
                    }}
                }}
            }}
        }}
    }}
}}
''')
print(f"Made {len(groups)} apps for {len(names)} frameworks")

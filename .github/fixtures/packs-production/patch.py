from pathlib import Path
src = Path("SarahIA/SarahIA/SarahIAApp.swift")
body = src.read_text()
needle = "        SarahEnginePackInstaller.shared.resumeAfterForegrounding()\n"
assert body.count(needle) == 1, "Scene hook changed"
src.write_text(body.replace(needle, needle + """        #if targetEnvironment(simulator) && DEBUG
        LAMPackQA.startIfRequested()
        #endif
""", 1) + "\n" + Path(".github/fixtures/packs-production/Probe.swift").read_text())

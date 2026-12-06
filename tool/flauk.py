#!/usr/bin/env python3
"""Finds every Dart/Flutter project under the flauk checkout.

  flauk.py mk      make variables for every project (read by the Makefile)
  flauk.py list    one line per project
  flauk.py link    write pubspec_overrides.yaml so apps use the local libraries
"""
import os
import re
import sys
from pathlib import Path

import yaml

ROOT = Path(__file__).resolve().parent.parent
SKIP = {
    "build", ".dart_tool", ".git", ".idea", ".puffins", "node_modules",
    "android", "ios", "linux", "macos", "windows", "web", "lib", "test",
    "assets", "integration_test", "tool", "ephemeral", "example",
}
MAX_DEPTH = 5
OVERRIDES_HEADER = "# Written by flauk (make deps): local checkouts of flauk libraries.\n"


class Project:
    def __init__(self, path: Path, spec: dict):
        self.dir = path
        self.spec = spec
        self.name = spec["name"]
        self.workspace = spec.get("resolution") == "workspace"
        platform_dirs = ("android", "ios", "linux", "macos", "windows", "web")
        self.is_app = (path / "lib/main.dart").is_file() and any((path / d).is_dir() for d in platform_dirs)
        self.deps = set(spec.get("dependencies") or {}) | set(spec.get("dev_dependencies") or {})
        self.repo = next((p for p in [path, *path.parents] if (p / ".git").exists()), ROOT)

    @property
    def rel(self) -> str:
        return os.path.relpath(self.dir, ROOT)

    def platforms(self) -> list[str]:
        found = []
        if any((self.dir / "android/app" / f).is_file() for f in ("build.gradle.kts", "build.gradle")):
            found.append("android")
        if (self.dir / "linux/CMakeLists.txt").is_file():
            found.append("linux")
        if (self.dir / "web/index.html").is_file():
            found.append("web")
        return found

    def package(self) -> str:
        for f in ("build.gradle.kts", "build.gradle"):
            gradle = self.dir / "android/app" / f
            if gradle.is_file():
                m = re.search(r'applicationId\s*=?\s*"([^"]+)"', gradle.read_text())
                if m:
                    return m.group(1)
        return ""

    def binary(self) -> str:
        cmake = self.dir / "linux/CMakeLists.txt"
        if cmake.is_file():
            m = re.search(r'set\(BINARY_NAME\s+"([^"]+)"\)', cmake.read_text())
            if m:
                return m.group(1)
        return self.name

    def version(self) -> str:
        return str(self.spec.get("version", ""))


def scan():
    projects, workspaces = [], {}

    def walk(path: Path, depth: int):
        spec_file = path / "pubspec.yaml"
        if spec_file.is_file() and path != ROOT:
            spec = yaml.safe_load(spec_file.read_text()) or {}
            if "workspace" in spec:
                workspaces[path] = spec["workspace"] or []
            elif "name" in spec:
                projects.append(Project(path, spec))
        if depth >= MAX_DEPTH:
            return
        for child in sorted(path.iterdir()):
            if child.is_dir() and child.name not in SKIP and not child.name.startswith("."):
                walk(child, depth + 1)

    walk(ROOT, 0)
    names = {}
    for p in projects:
        if p.name in names:
            sys.exit(f"flauk: two projects are named {p.name}: {names[p.name].rel} and {p.rel}")
        names[p.name] = p
    return projects, workspaces


def workspace_root(p: Project, workspaces) -> Path | None:
    if not p.workspace:
        return None
    return next((w for w in p.dir.parents if w in workspaces), None)


def cmd_mk(projects, workspaces):
    apps = [p for p in projects if p.is_app]
    libs = [p for p in projects if not p.is_app]
    lib_names = {p.name for p in libs}
    out = [f"APPS := {' '.join(p.name for p in apps)}", f"LIBS := {' '.join(p.name for p in libs)}"]
    for p in projects:
        ws = workspace_root(p, workspaces)
        out += [
            f"{p.name}.title := {p.name[:1].upper() + p.name[1:]}",
            f"{p.name}.libs := {' '.join(sorted((p.deps & lib_names) - {p.name}))}",
            f"{p.name}.dir := {p.rel}",
            f"{p.name}.repo := {os.path.relpath(p.repo, ROOT)}",
            f"{p.name}.in_repo := {os.path.relpath(p.dir, p.repo)}",
            f"{p.name}.pub_dir := {os.path.relpath(ws or p.dir, ROOT)}",
            f"{p.name}.platforms := {' '.join(p.platforms()) if p.is_app else ''}",
            f"{p.name}.package := {p.package()}",
            f"{p.name}.bin := {p.binary()}",
            f"{p.name}.has_test := {'1' if (p.dir / 'test').is_dir() else ''}",
            f"{p.name}.has_device_test := {'1' if (p.dir / 'integration_test').is_dir() else ''}",
            f"{p.name}.has_android_test := {'1' if (p.dir / 'android/app/src/test').is_dir() else ''}",
        ]
    print("\n".join(out))


def cmd_list(projects, workspaces):
    width = max((len(p.name) for p in projects), default=0)
    for p in sorted(projects, key=lambda p: (not p.is_app, p.name)):
        kind = "app" if p.is_app else "lib"
        extra = " ".join(p.platforms()) if p.is_app else ""
        print(f"{p.name:<{width}}  {kind}  {p.version() or '-':<10} {p.rel:<36} {extra}")


def cmd_link(projects, workspaces):
    libs = {p.name: p for p in projects if not p.is_app}
    # Overrides go where pub reads them: the workspace root for members, else the package.
    targets: dict[Path, tuple[set[str], set[str]]] = {}
    for p in projects:
        root = workspace_root(p, workspaces) or p.dir
        wanted, members = targets.setdefault(root, (set(), set()))
        wanted |= {d for d in p.deps if d in libs}
        if root != p.dir:
            members.add(p.name)
    for root, (wanted, members) in sorted(targets.items()):
        links = {n: libs[n] for n in sorted(wanted - members) if libs[n].dir != root}
        file = root / "pubspec_overrides.yaml"
        if not links:
            if file.is_file() and file.read_text().startswith(OVERRIDES_HEADER):
                file.unlink()
            continue
        if file.is_file() and not file.read_text().startswith(OVERRIDES_HEADER):
            sys.exit(f"flauk: {file} was not written by flauk; merge or remove it")
        body = {"dependency_overrides": {n: {"path": os.path.relpath(l.dir, root)} for n, l in links.items()}}
        text = OVERRIDES_HEADER + yaml.safe_dump(body, sort_keys=True)
        if not file.is_file() or file.read_text() != text:
            file.write_text(text)
            print(f"linked {', '.join(links)} into {os.path.relpath(root, ROOT)}")


if __name__ == "__main__":
    commands = {"mk": cmd_mk, "list": cmd_list, "link": cmd_link}
    if len(sys.argv) != 2 or sys.argv[1] not in commands:
        sys.exit(__doc__)
    commands[sys.argv[1]](*scan())

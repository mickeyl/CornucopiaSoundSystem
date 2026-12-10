#!/usr/bin/env python3
"""Build a portable Apple Silicon app, sign it, notarize it and create a ZIP."""
import argparse
import hashlib
import json
import os
from pathlib import Path
import platform
import re
import shutil
import subprocess
import sys
import tarfile
import urllib.request

ROOT = Path(__file__).resolve().parent.parent


def run(*args, capture=False, **kwargs):
    return subprocess.run(args, check=True, text=True, stdout=subprocess.PIPE if capture else sys.stderr, **kwargs).stdout


def dependencies(binary):
    lines = run('otool', '-L', str(binary), capture=True).splitlines()[1:]
    result = [line.strip().split(' (compatibility')[0] for line in lines]
    return result[1:] if binary.suffix == '.dylib' else result


def main():
    parser = argparse.ArgumentParser(description=__doc__, epilog='Requires Homebrew, a Developer ID signing identity and a notarytool keychain profile. Prints the release archive path on success.')
    parser.add_argument('--identity', default='Developer ID Application: Michael Lauer (NANNL9SK66)')
    parser.add_argument('--notary-profile', default='NOTARIZE')
    parser.add_argument('--output', type=Path, default=ROOT / '.build/release-dist')
    parser.add_argument('--skip-build', action='store_true', help='Repackage an existing release app when only packaging scripts changed')
    args = parser.parse_args()
    if platform.machine() != 'arm64':
        parser.error('This release target builds for Apple Silicon; run it on an arm64 Mac.')
    output = args.output.resolve()
    output.mkdir(parents=True, exist_ok=True)
    app = output / 'Cornucopia.app'
    env = dict(os.environ, PAULINCHE_BUILD_CONFIG='release', PAULINCHE_PACKAGE_ONLY='1', PAULINCHE_APP_BUNDLE=str(app), PAULINCHE_BUNDLE_IDENTIFIER='media.vanille.CornucopiaSoundSystem')
    print('Building Cornucopia for Apple Silicon...', file=sys.stderr)
    if not args.skip_build:
        run(str(ROOT / 'Scripts/run-paulinche-app.sh'), env=env, cwd=ROOT)
    if not (app / 'Contents/MacOS/Paulinche').is_file():
        parser.error('No release app found; run without --skip-build first.')
    # Always relocate a pristine binary; interrupted packaging may have
    # already rewritten the previous copy's load commands.
    shutil.copy2(ROOT / '.build/release/PaulincheApp', app / 'Contents/MacOS/Paulinche')
    build = run('git', 'rev-list', '--count', 'HEAD', capture=True, cwd=ROOT).strip()
    for plist in (app / 'Contents').rglob('Info.plist'):
        run('/usr/libexec/PlistBuddy', '-c', f'Set :CFBundleVersion {build}', str(plist))
    revision = run('git', 'rev-parse', '--short', 'HEAD', capture=True, cwd=ROOT).strip()
    run('/usr/libexec/PlistBuddy', '-c', f'Set :PaulincheGitShortHash {revision}', str(app / 'Contents/Info.plist'))
    frameworks = app / 'Contents/Frameworks'
    if frameworks.exists():
        shutil.rmtree(frameworks)
    frameworks.mkdir()
    licenses = app / 'Contents/Resources/ThirdParty'
    if licenses.exists():
        shutil.rmtree(licenses)
    licenses.mkdir()
    shutil.copy2(ROOT / 'LICENSE', licenses / 'Cornucopia-LICENSE')
    shutil.copy2(ROOT / 'THIRD_PARTY_NOTICES.md', licenses / 'THIRD_PARTY_NOTICES.md')
    residfp = ROOT / 'Sources/CResidfp/libresidfp'
    shutil.copy2(residfp / 'COPYING', licenses / 'libresidfp-COPYING')
    shutil.copy2(residfp / 'AUTHORS', licenses / 'libresidfp-AUTHORS')
    for name in ('CompleteControl', 'CornucopiaCore'):
        for parent in (ROOT.parent, ROOT.parent.parent):
            candidate = parent / name / 'LICENSE'
            if candidate.exists():
                shutil.copy2(candidate, licenses / f'{name}-LICENSE')
                break
    cellar = output / 'bottle-sources'
    cellar.mkdir(exist_ok=True)
    bottles = {}
    inventory = {}

    def bottle_library(reference):
        # Tahoe bottles keep the advertised macOS 26 floor even when the
        # developer's installed Homebrew libraries were built on macOS 27.
        normalized = reference.replace('@@HOMEBREW_PREFIX@@', '/opt/homebrew').replace('@@HOMEBREW_CELLAR@@', '/opt/homebrew/Cellar')
        match = re.match(r'^/opt/homebrew/(?:opt|Cellar)/([^/]+)/', normalized)
        if not match:
            raise RuntimeError(f'Cannot resolve bundled dependency: {reference}')
        formula = match[1]
        if formula not in bottles:
            run('brew', 'fetch', '--os=tahoe', '--arch=arm', '--formula', formula)
            archive = Path(run('brew', '--cache', '--os=tahoe', '--arch=arm', '--formula', formula, capture=True).strip())
            destination = cellar / formula
            if destination.exists():
                shutil.rmtree(destination)
            destination.mkdir()
            with tarfile.open(archive) as source:
                source.extractall(destination, filter='tar')
            bottles[formula] = destination
            roots = list(destination.glob('*/*'))
            metadata = json.loads(run('brew', 'info', '--json=v2', '--formula', formula, capture=True))['formulae'][0]
            inventory[formula] = {key: metadata[key] for key in ('name', 'versions', 'license', 'homepage', 'urls')}
            notices = licenses / formula
            notices.mkdir(exist_ok=True)
            # Bottles sometimes omit the full license text. Keep notices from
            # the matching source archive, alongside its source URL and checksum.
            stable = metadata['urls']['stable']
            source_archive = cellar / (formula + '-source.tar')
            if not source_archive.exists():
                version = metadata['versions']['stable']
                mirrors = {
                    'libxmp': f'https://github.com/libxmp/libxmp/releases/download/libxmp-{version}/libxmp-{version}.tar.gz',
                    'freetype': f'https://download.savannah.gnu.org/releases/freetype/freetype-{version}.tar.xz',
                    'libpng': f'https://distfiles.macports.org/libpng/libpng-{version}.tar.xz',
                }
                url = mirrors.get(formula, stable['url'])
                request = urllib.request.Request(url, headers={'User-Agent': 'Mozilla/5.0'})
                with urllib.request.urlopen(request, timeout=120) as response, source_archive.open('wb') as stream:
                    shutil.copyfileobj(response, stream)
            if stable.get('checksum') and hashlib.sha256(source_archive.read_bytes()).hexdigest() != stable['checksum']:
                raise RuntimeError(f'Source checksum mismatch for {formula}')
            with tarfile.open(source_archive) as source:
                for member in source.getmembers():
                    basename = Path(member.name).name.upper()
                    if member.isfile() and any(word in basename for word in ('COPYING', 'LICENSE', 'COPYRIGHT')):
                        stream = source.extractfile(member)
                        if stream is not None:
                            (notices / member.name.replace('/', '_')).write_bytes(stream.read())
            for base in roots:
                for pattern in ('*LICENSE*', '*COPYING*', '*AUTHORS*', 'README*', 'sbom.spdx.json'):
                    for notice in base.glob(pattern):
                        if notice.is_file():
                            shutil.copy2(notice, notices / notice.name)
        matches = list(bottles[formula].glob(f'*/*/lib/{Path(reference).name}'))
        if len(matches) != 1:
            raise RuntimeError(f'Expected one library for {reference}, found {matches}')
        return matches[0].resolve()

    bundled = set()

    def bundle(source, destination, executable=False):
        for reference in dependencies(source):
            if reference.startswith(('/System/', '/usr/lib/')):
                continue
            if reference.startswith(('@rpath/', '@loader_path/')):
                resolved = (source.parent / reference.split('/', 1)[1]).resolve()
                if not resolved.is_file():
                    raise RuntimeError(f'Cannot resolve {reference} beside {source}')
            else:
                resolved = bottle_library(reference)
            name = Path(reference).name
            target = frameworks / name
            if name not in bundled:
                bundled.add(name)
                shutil.copy2(resolved, target)
                target.chmod(0o755)
                run('install_name_tool', '-id', '@loader_path/' + name, str(target))
                bundle(resolved, target)
                minimums = re.findall(r'minos (\d+\.\d+)', run('xcrun', 'vtool', '-show-build', str(target), capture=True))
                if not minimums or any(tuple(map(int, v.split('.'))) > (26, 0) for v in minimums):
                    raise RuntimeError(f'{name} does not meet the macOS 26 deployment floor: {minimums}')
            new = ('@executable_path/../Frameworks/' if executable else '@loader_path/') + name
            run('install_name_tool', '-change', reference, new, str(destination))

    binary = app / 'Contents/MacOS/Paulinche'
    bundle(binary, binary, executable=True)
    (licenses / 'dependencies.json').write_text(json.dumps(inventory, indent=2) + '\n')
    # LGPL libraries remain separate, replaceable dylibs. Library validation
    # must allow the user's replacements and third-party Audio Units.
    entitlements = output / 'release.entitlements'
    entitlements.write_text('''<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict><key>com.apple.security.cs.disable-library-validation</key><true/></dict></plist>
''')
    for dylib in sorted(frameworks.glob('*.dylib')):
        run('codesign', '--force', '--timestamp', '--options', 'runtime', '--sign', args.identity, str(dylib))
    for resource in sorted((app / 'Contents/Resources').glob('*.bundle')):
        run('codesign', '--force', '--timestamp', '--sign', args.identity, str(resource))
    run('codesign', '--force', '--timestamp', '--options', 'runtime', '--entitlements', str(entitlements), '--sign', args.identity, str(app))
    run('codesign', '--verify', '--deep', '--strict', str(app))
    notarize = output / 'notarize.zip'
    run('ditto', '-c', '-k', '--keepParent', str(app), str(notarize))
    result = json.loads(run('xcrun', 'notarytool', 'submit', str(notarize), '--keychain-profile', args.notary_profile, '--wait', '--output-format', 'json', capture=True))
    (output / 'notarization.json').write_text(json.dumps(result, indent=2) + '\n')
    if result.get('status') != 'Accepted':
        raise RuntimeError(f'Notarization was not accepted; see {output / "notarization.json"}')
    run('xcrun', 'stapler', 'staple', str(app))
    run('xcrun', 'stapler', 'validate', str(app))
    run('spctl', '--assess', '--type', 'execute', '--verbose=2', str(app))
    version = run('/usr/libexec/PlistBuddy', '-c', 'Print CFBundleShortVersionString', str(app / 'Contents/Info.plist'), capture=True).strip()
    archive = output / f'CornucopiaSoundSystem-{version}-macos-arm64.zip'
    run('ditto', '-c', '-k', '--keepParent', str(app), str(archive))
    print(archive)


if __name__ == '__main__':
    try:
        main()
    except (subprocess.CalledProcessError, RuntimeError, OSError) as error:
        print(f'Release failed: {error}', file=sys.stderr)
        sys.exit(1)

"""Check project references and source membership without opening Xcode."""
import json
import os
import plistlib
import re
from pathlib import Path
import subprocess
import xml.etree.ElementTree as ET

os.chdir(Path(__file__).resolve().parents[1])
project = Path('Tilt.xcodeproj')
model = json.loads(subprocess.check_output(['plutil','-convert','json','-o','-',str(project/'project.pbxproj')]))
obj = model['objects']
root = obj[model['rootObject']]
assert len(root['targets']) == 2
files = {}
for gid in obj[root['mainGroup']]['children']:
    group = obj[gid]
    if 'path' not in group:
        continue
    for identifier in group['children']:
        if obj[identifier]['isa'] == 'PBXVariantGroup':
            table = obj[identifier]['name']
            files[identifier] = Path(group['path']) / table
            languages = {obj[child]['name'] for child in obj[identifier]['children']}
            assert languages == set(root['knownRegions']) - {'Base'}
            for child in obj[identifier]['children']:
                entry = obj[child]
                assert entry['path'] == entry['name'] + '.lproj/' + table
                assert (Path(group['path']) / entry['path']).is_file()
            continue
        path = Path(group['path']) / obj[identifier]['path']
        assert (path / "icon.json").is_file() if path.suffix == ".icon" else path.is_file(), path
        files[identifier] = path
for tid in root['targets']:
    target = obj[tid]
    name = target['name']
    folder = {'Tilt Mac':'Mac','Tilt':'Duo'}[name]
    scheme = ET.parse(project / 'xcshareddata' / 'xcschemes' / (name+'.xcscheme'))
    refs = scheme.findall('.//BuildableReference')
    assert len(refs)>=2 and all(r.get('BlueprintIdentifier')==tid for r in refs)
    sources = [files[obj[f]['fileRef']] for phase in target['buildPhases']
               if obj[phase]['isa']=='PBXSourcesBuildPhase' for f in obj[phase]['files']]
    resources = [files[obj[f]['fileRef']] for phase in target['buildPhases']
                 if obj[phase]['isa']=='PBXResourcesBuildPhase' for f in obj[phase]['files']]
    assert Path('Config/Tilt.icon') in resources
    if folder == 'Duo':
        manifest = Path('Resources/PrivacyInfo.xcprivacy')
        assert manifest in resources
        privacy = plistlib.loads(manifest.read_bytes())
        reasons = {entry['NSPrivacyAccessedAPIType']: entry['NSPrivacyAccessedAPITypeReasons']
                   for entry in privacy['NSPrivacyAccessedAPITypes']}
        assert 'CA92.1' in reasons['NSPrivacyAccessedAPICategoryUserDefaults']
        assert '35F9.1' in reasons['NSPrivacyAccessedAPICategorySystemBootTime']
    for table in ('Localizable.strings', 'InfoPlist.strings'):
        assert Path('Resources') / table in resources
    expected = [*Path('Shared').glob('*.swift'),*Path(folder).glob('*.swift')]
    if folder == 'Mac':
        expected.extend([Path('Duo/Client.swift'), Path('Duo/Sound.swift')])
    assert sorted(expected) == sorted(sources), (name, expected, sources)
    assert sum('@main' in f.read_text() for f in sources)==1
    for config in obj[target['buildConfigurationList']]['buildConfigurations']:
        settings = obj[config]['buildSettings']
        plist = Path(settings['INFOPLIST_FILE'])
        assert plist.is_file()
        if folder == 'Duo':
            assert plistlib.loads(plist.read_bytes()).get('ITSAppUsesNonExemptEncryption') is False, name
        assert settings['ASSETCATALOG_COMPILER_APPICON_NAME'] == 'Tilt'
        assert settings['SDKROOT'] == ('macosx' if folder=='Mac' else 'iphoneos')
    print(f'PASS · {name} scheme and {len(sources)} sources')

def read_strings(language, table):
    path = Path('Resources') / (language + '.lproj') / (table + '.strings')
    return json.loads(subprocess.check_output(['plutil', '-convert', 'json', '-o', '-', path]))

# Foundation uses the English copy as the key. Check the developer’s
# format strings and translations so a bad placeholder cannot reach printf.
languages = set(root['knownRegions']) - {'Base'}
assert languages == {'en', 'fr', 'de', 'it', 'ja'}
english = read_strings('en', 'Localizable')
permissions = {k: v for p in Path('Config').glob('*.plist')
               for k, v in plistlib.loads(p.read_bytes()).items() if k.endswith('UsageDescription')}
assert read_strings('en', 'InfoPlist') == permissions
for language in sorted(languages):
    for table, base in [('Localizable', english), ('InfoPlist', permissions)]:
        values = read_strings(language, table)
        assert values.keys() == base.keys(), (language, table, values.keys() ^ base.keys())
        for key, value in values.items():
            assert value.strip(), (language, key)
            assert value.count('%@') == key.count('%@') and '%' not in value.replace('%@', ''), (language, key)
    print(f'PASS · {language} · {len(english)} strings and {len(permissions)} permission descriptions')

for folder in ('Shared', 'Mac', 'Duo'):
    for source in Path(folder).glob('*.swift'):
        for key in re.findall(r'L10n\.(?:text|format)\(\s*"([^"]+)"', source.read_text()):
            assert key in english, (source, key)

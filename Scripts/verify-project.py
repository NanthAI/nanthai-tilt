"""Check project references and source membership without opening Xcode."""
import json
import os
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
    expected = [*Path('Shared').glob('*.swift'),*Path(folder).glob('*.swift')]
    if folder == 'Mac':
        expected.extend([Path('Duo/Client.swift'), Path('Duo/Sound.swift')])
    assert sorted(expected) == sorted(sources), (name, expected, sources)
    assert sum('@main' in f.read_text() for f in sources)==1
    for config in obj[target['buildConfigurationList']]['buildConfigurations']:
        settings = obj[config]['buildSettings']
        assert Path(settings['INFOPLIST_FILE']).is_file()
        assert settings['ASSETCATALOG_COMPILER_APPICON_NAME'] == 'Tilt'
        assert settings['SDKROOT'] == ('macosx' if folder=='Mac' else 'iphoneos')
    print(f'PASS · {name} scheme and {len(sources)} sources')

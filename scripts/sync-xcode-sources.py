#!/usr/bin/env python3
"""Add new Swift sources and resource folders to the Xcode project without rebuilding existing IDs."""
from pathlib import Path
import hashlib,re
root=Path(__file__).resolve().parents[1]; project=root/'ViePDF.xcodeproj/project.pbxproj'; text=project.read_text()
def identifier(value): return hashlib.sha1(('VioPDF:'+value).encode()).hexdigest()[:24].upper()
main=re.search(r'mainGroup = ([A-F0-9]+);',text).group(1)
def add_main(line):
    global text
    pattern=r'('+main+r'[^\n]*\n\s*isa = PBXGroup;\n\s*children = \(\n)'
    text,count=re.subn(pattern,lambda m:m[1]+line,text,count=1)
    if count!=1: raise RuntimeError('Main group missing')
for p in sorted((root/'ViePDF/Sources').rglob('*.swift')):
    if f'/* {p.name} */ = {{isa = PBXFileReference;' in text: continue
    rel=str(p.relative_to(root)); ref=identifier(rel); build=identifier(rel+':build')
    text=text.replace('/* End PBXBuildFile section */',f'\t\t{build} /* {p.name} in Sources */ = {{isa = PBXBuildFile; fileRef = {ref} /* {p.name} */; }};\n/* End PBXBuildFile section */')
    text=text.replace('/* End PBXFileReference section */',f'\t\t{ref} /* {p.name} */ = {{isa = PBXFileReference; lastKnownFileType = sourcecode.swift; path = "{rel}"; sourceTree = SOURCE_ROOT; }};\n/* End PBXFileReference section */')
    text=re.sub(r'(isa = PBXSourcesBuildPhase;\n\s*buildActionMask = [^\n]+\n\s*files = \(\n)',lambda m:m[1]+f'\t\t\t\t{build} /* {p.name} in Sources */,\n',text,count=1)
    add_main(f'\t\t\t\t{ref} /* {p.name} */,\n')
for name in ['Localization','en.lproj','vi.lproj']:
    # IDs come from the pre-rename path so existing references stay stable.
    resource='ViePDF/Resources/'+name;legacy='MoPDF/Resources/'+name;ref=identifier(legacy);build=identifier(legacy+':build')
    if ref not in text:
        text=text.replace('/* End PBXBuildFile section */',f'\t\t{build} /* {name} in Resources */ = {{isa = PBXBuildFile; fileRef = {ref} /* {name} */; }};\n/* End PBXBuildFile section */')
        text=text.replace('/* End PBXFileReference section */',f'\t\t{ref} /* {name} */ = {{isa = PBXFileReference; lastKnownFileType = folder; path = "{resource}"; sourceTree = SOURCE_ROOT; }};\n/* End PBXFileReference section */')
        text=re.sub(r'(isa = PBXResourcesBuildPhase;\n\s*buildActionMask = [^\n]+\n\s*files = \(\n)',lambda m:m[1]+f'\t\t\t\t{build} /* {name} in Resources */,\n',text,count=1)
        add_main(f'\t\t\t\t{ref} /* {name} */,\n')
# Preserve the caller's release version; source synchronization must not change it.
project.write_text(text)
print('Synced Xcode sources and resources')

import sys,re
# usage: addfiles.py <group-id> <prefix> file...
p='Pipeline/Pipeline.xcodeproj/project.pbxproj'
s=open(p).read()
group,prefix=sys.argv[1],sys.argv[2]
files=sys.argv[3:]
n=0
bf=[];fr=[];grp=[];src=[]
for f in files:
    while True:
        n+=1
        ref=f"{prefix}{n:04d}"; build=f"{prefix}{n+5000:04d}"
        if ref not in s and build not in s: break
    bf.append(f"\t\t{build} /* {f} in Sources */ = {{isa = PBXBuildFile; fileRef = {ref} /* {f} */; }};\n")
    fr.append(f"\t\t{ref} /* {f} */ = {{isa = PBXFileReference; lastKnownFileType = sourcecode.swift; path = {f}; sourceTree = \"<group>\"; }};\n")
    grp.append(f"\t\t\t\t{ref} /* {f} */,\n")
    src.append(f"\t\t\t\t{build} /* {f} in Sources */,\n")
def ins_after(marker, text):
    global s
    assert s.count(marker)==1, marker[:40]
    i=s.index(marker)+len(marker); s=s[:i]+text+s[i:]
ins_after("/* Begin PBXBuildFile section */\n", "".join(bf))
ins_after("/* Begin PBXFileReference section */\n", "".join(fr))
m=re.search(r"\t\t"+group+r" /\* [^*]+ \*/ = \{\n\t\t\tisa = PBXGroup;\n\t\t\tchildren = \(\n", s)
i=m.end(); s=s[:i]+"".join(grp)+s[i:]
ins_after("\t\t\t\t000000000000000000000054 /* Constants.swift in Sources */,\n", "".join(src))
open(p,'w').write(s)
print("added",files)

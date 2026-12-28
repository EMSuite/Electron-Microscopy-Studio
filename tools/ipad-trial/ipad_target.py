"""Lets the EMStudioPad target compile the folder EMStudio too, under the module name EMStudio.  pad1.py <pbxproj> [Product ...]"""
import re, sys

p, products = sys.argv[1], sys.argv[2:]
s = open(p).read()
FOLDER = "B00000000000000000000003 /* EMStudio */"

if "1A0000000000000000000104" not in s:
    s = s.replace("/* End PBXFileSystemSynchronizedBuildFileExceptionSet section */", """		1A0000000000000000000104 /* Exceptions for "EMStudio" folder in "EMStudioPad" target */ = {
			isa = PBXFileSystemSynchronizedBuildFileExceptionSet;
			membershipExceptions = (
				"Info-Direct.plist",
				Info.plist,
			);
			target = 1A0000000000000000000001 /* EMStudioPad */;
		};
/* End PBXFileSystemSynchronizedBuildFileExceptionSet section */""", 1)
    own = "				B00000000000000000000004 /* Exceptions for \"EMStudio\" folder in \"EMStudio\" target */,\n"
    assert s.count(own) == 1
    s = s.replace(own, own + "				1A0000000000000000000104 /* Exceptions for \"EMStudio\" folder in \"EMStudioPad\" target */,\n")
    groups = "			fileSystemSynchronizedGroups = (\n				1A0000000000000000000003 /* EMStudioPad */,\n"
    assert s.count(groups) == 1
    s = s.replace(groups, groups + "				" + FOLDER + ",\n")
    s, n = re.subn(r'(PRODUCT_BUNDLE_IDENTIFIER = com\.mac4dstem\.macTEM;\n)(\t+PRODUCT_NAME = "\$\(TARGET_NAME\)";\n\t+SWIFT_PACKAGE_NAME)',
                   r'\1				PRODUCT_MODULE_NAME = EMStudio;\n\2', s)
    print("module name set in", n, "configurations")

for i, name in enumerate(products):
    if f"{name} in Frameworks (Pad)" in s:
        continue
    dep = re.search(r"\t\t([0-9A-F]{24}) /\* %s \*/ = \{\s*isa = XCSwiftPackageProductDependency;" % name, s).group(1)
    bid = "1A00000000000000000002%02X" % (int(re.findall(r"1A00000000000000000002([0-9A-F]{2})", s)[-1], 16) + 1 if "1A00000000000000000002" in s else 0)
    s = s.replace("/* End PBXBuildFile section */", f"\t\t{bid} /* {name} in Frameworks (Pad) */ = {{isa = PBXBuildFile; productRef = {dep} /* {name} */; }};\n/* End PBXBuildFile section */", 1)
    phase = s.index("1A0000000000000000000006 /* Frameworks */ = {")
    at = s.index("files = (\n", phase) + len("files = (\n")
    s = s[:at] + f"\t\t\t\t{bid} /* {name} in Frameworks (Pad) */,\n" + s[at:]
    target = s.index("1A0000000000000000000001 /* EMStudioPad */ = {\n\t\t\tisa = PBXNativeTarget")
    at = s.index("packageProductDependencies = (\n", target) + len("packageProductDependencies = (\n")
    s = s[:at] + f"\t\t\t\t{dep} /* {name} */,\n" + s[at:]
    print("linked", name)
open(p, "w").write(s)

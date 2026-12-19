"""Convert a single demo run's detector report into Jenkins-readable JUnit XML."""

import json
import sys
import xml.etree.ElementTree as ET


def convert(report_path, output_path):
    with open(report_path, encoding="utf-8") as source:
        report = json.load(source)

    outcomes = report["outcomes"]
    suite = ET.Element(
        "testsuite",
        name="DemoAppTests",
        tests=str(outcomes["total"]),
        failures=str(outcomes["failed"]),
        errors="0",
        skipped=str(outcomes["skipped"] + outcomes["expectedFailure"]),
    )
    for test in report["tests"]:
        counts = test["outcomes"]
        if counts["total"] != 1:
            raise ValueError("The Jenkins demo JUnit report requires one attempt per test.")
        classname, name = test["testID"].rsplit("/", 1)
        case = ET.SubElement(suite, "testcase", classname=classname, name=name)
        if counts["failed"]:
            ET.SubElement(case, "failure", message="Demo assertion failed")
        elif counts["skipped"] or counts["expectedFailure"]:
            ET.SubElement(case, "skipped")

    ET.ElementTree(suite).write(output_path, encoding="utf-8", xml_declaration=True)


if __name__ == "__main__":
    convert(sys.argv[1], sys.argv[2])

#!/bin/bash
set -euo pipefail
swiftc AIChat/Models.swift AIChat/APIClient.swift AIChat/SchoolSkills.swift AIChat/ColumnMath.swift AIChat/FractionCalc.swift Tests/main.swift -o "${TMPDIR:-/tmp}/aichat-regression"
"${TMPDIR:-/tmp}/aichat-regression"

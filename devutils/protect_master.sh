#!/bin/sh
# Copyright (c) 2026 The davidium Authors. All rights reserved.
# Use of this source code is governed by a BSD-style license that can be
# found in the LICENSE file.
#
# Require pull requests and code-owner review on the default branch.
#
# Run once as the repository owner after making the repository public (or on a
# plan that supports branch protection). Needs an authenticated `gh` CLI.
# The owner keeps the ability to push directly because enforce_admins is off.
# Linear history is not required: pull requests are merged with merge commits.
#
# Usage: ./devutils/protect_master.sh [owner/repo] [branch]

set -eu

repo="${1:-tuxpepe1893/davidium}"
branch="${2:-master}"

gh api --method PUT "repos/${repo}/branches/${branch}/protection" --input - <<'EOF'
{
  "required_status_checks": null,
  "enforce_admins": false,
  "required_pull_request_reviews": {
    "require_code_owner_reviews": true,
    "required_approving_review_count": 1,
    "dismiss_stale_reviews": true
  },
  "restrictions": null,
  "required_linear_history": false,
  "allow_force_pushes": false,
  "allow_deletions": false
}
EOF

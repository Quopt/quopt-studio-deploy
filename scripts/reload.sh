#!/bin/sh
# Copyright (C) 2026 Quopt IT Services B.V. SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Quopt-Commercial. Dual licensed: AGPL-3.0 or a commercial licence, see LICENSING.md.
# Called by lego after a renewal: nginx picks up the new certificate.
nginx -s reload && echo "Quopt Studio: certificate renewed, nginx reloaded"

"""Assertions for Tjikup files apply fixtures."""

# Direct applies are silent on a no-op. Request --workflow-output to verify
# an explicit zero-change result without depending on the icon or label.
UNCHANGED_REPORT = r"(?m)^SKIP .* 0 changed, [0-9]+ unchanged$"

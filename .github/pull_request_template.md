**What this changes**

**Why it helps** (Microsoft documentation, a WSL issue, or a real case before/after with `wsldoc.ps1 scan`)

**Checklist**
- [ ] Tests pass (`pwsh -File tests/Run-Tests.ps1`)
- [ ] `Why` and `Tradeoff` explain the benefit and the cost
- [ ] Undo puts every value back (a test applies and undoes it), or the check is marked `OneWay`
- [ ] Nothing runs inside a distro left out with `-Only`
- [ ] README table updated (if a check was added)
- [ ] Tried on real Windows: Windows and WSL version, or "not tried"

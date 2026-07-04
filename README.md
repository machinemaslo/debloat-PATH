![debloat PATH](banner.svg)
## About
Powershell script that scans your Machine PATH for duplicates and unresolved entries, and removes them to reduce the amount of entries.

I had a problem of my PATH variables working only in my terminal, but not for editors like Zed, it couldn't use my new entries even after restarting, same thing with OpenCode.

Then I found out that my PATH was bloated with duplicate and non-existent entries, I tried searching a script to get rid of that but found nothing.

So I just wrote it myself.

## Flags
By default the script does not change anything without flags.

### -Apply
Makes the script to clear up PATH
```powershell
.\debloat-PATH.ps1 -Apply
```

### -RemoveUnresolved
Removes unresolved entries when paired with -Apply
```powershell
.\debloat-PATH.ps1 -Apply -RemoveUnresolved
```

### -BackupDir [string]
Defaults to your desktop. Use this if you want to change it.

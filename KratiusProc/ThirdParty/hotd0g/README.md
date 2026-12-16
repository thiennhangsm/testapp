# hotd0g (GPL-3.0)

`Hotd0gShim.m` / `Hotd0gShim.h` are derived from [lostfnm/hotd0g](https://github.com/lostfnm/hotd0g) (`poc/hotd0g`).

Kratius Hidden uses `hd_connect()`, `hd_fid_grant()` (inode bootstrap through **512**, upstream hotd0g), and `hd_photos_grant()` for paths under `/private/var/containers`.

**iOS 27.3 RC:** signed IPAs must embed `application-identifier` = `com.kratius.kratiusproc` (see `KratiusProc.entitlements`) or `siriactionsd` may drop the XPC connection (4097) and Hide iCloud / MDM / Screen Time all fail.

Full license text: `LICENSE` in this directory.
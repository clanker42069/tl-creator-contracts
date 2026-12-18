// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import "forge-std-1.14.0/Test.sol";
import {Strings} from "@openzeppelin-contracts-5.6.1/utils/Strings.sol";
import {Clones} from "@openzeppelin-contracts-5.6.1/proxy/Clones.sol";
import {ERC7160TL} from "src/erc-721/multi-metadata/ERC7160TL.sol";
import {OwnableAccessControlUpgradeable} from "src/lib/OwnableAccessControlUpgradeable.sol";

/// @notice Tests for the v4.2.0 ERC-7160 metadata model: own entries + shared log (ALL / RANGE / SET, append modes),
///         chronological merge, stable pins, updates (#66), caps, float vs mint time, and editions-style usage (#67)
contract ERC7160TLSharedTest is Test {
    using Strings for uint256;

    ERC7160TL c;

    event MetadataUpdate(uint256 tokenId);
    event BatchMetadataUpdate(uint256 fromTokenId, uint256 toTokenId);
    event SharedUriAdded(uint256 indexed entryId, uint8 scope, uint8 appendMode);

    uint8 constant SCOPE_ALL = 0;
    uint8 constant SCOPE_RANGE = 1;
    uint8 constant SCOPE_SET = 2;
    uint8 constant APPEND_NONE = 0;
    uint8 constant APPEND_TOKEN_ID = 1;
    uint8 constant APPEND_INDEX = 2;
    event TokenUriPinned(uint256 indexed tokenId, uint256 indexed index);

    function setUp() public {
        c = new ERC7160TL(false);
        address[] memory admins = new address[](0);
        c.initialize("Test7160", "T7160", address(this), 1000, address(this), admins, true, address(0), 0, address(0));
    }

    /////////////////////////////////////////////////////////////////////
    // helpers
    /////////////////////////////////////////////////////////////////////

    function _ids(uint256 a) internal pure returns (uint256[] memory ids) {
        ids = new uint256[](1);
        ids[0] = a;
    }

    function _ids(uint256 a, uint256 b) internal pure returns (uint256[] memory ids) {
        ids = new uint256[](2);
        ids[0] = a;
        ids[1] = b;
    }

    function _ids(uint256 a, uint256 b, uint256 d) internal pure returns (uint256[] memory ids) {
        ids = new uint256[](3);
        ids[0] = a;
        ids[1] = b;
        ids[2] = d;
    }

    function _strs(string memory a) internal pure returns (string[] memory s) {
        s = new string[](1);
        s[0] = a;
    }

    function _strs(string memory a, string memory b) internal pure returns (string[] memory s) {
        s = new string[](2);
        s[0] = a;
        s[1] = b;
    }

    function _folder(string memory base, uint256 tokenId) internal pure returns (string memory) {
        return string(abi.encodePacked(base, "/", tokenId.toString()));
    }

    function _uris(uint256 tokenId) internal view returns (string[] memory uris) {
        (, uris,) = c.tokenURIs(tokenId);
    }

    function _assertUris(uint256 tokenId, string[] memory expected) internal view {
        string[] memory got = _uris(tokenId);
        assertEq(got.length, expected.length, "length");
        for (uint256 i = 0; i < got.length; i++) {
            assertEq(got[i], expected[i]);
        }
    }

    /////////////////////////////////////////////////////////////////////
    // deployment
    /////////////////////////////////////////////////////////////////////

    function test_clone_and_disabledImplementation() public {
        address impl = address(new ERC7160TL(true));
        address[] memory admins = new address[](0);
        vm.expectRevert();
        ERC7160TL(impl).initialize("a", "b", address(this), 0, address(this), admins, true, address(0), 0, address(0));

        ERC7160TL clone = ERC7160TL(Clones.clone(impl));
        clone.initialize("a", "b", address(this), 0, address(this), admins, true, address(0), 0, address(0));
        clone.mint(address(this), "m");
        clone.addTokenUris(_strs("shared"));
        assertEq(clone.VERSION(), "4.2.0");
        assertEq(clone.MAX_TOKEN_URIS(), 500);
        assertEq(clone.MAX_COLLECTION_URIS(), 500);
        assertEq(clone.MAX_TOKEN_GROUP_URIS(), 500);
        (, string[] memory uris,) = clone.tokenURIs(1);
        assertEq(uris.length, 2);
        assertEq(uris[1], "shared");
    }

    /////////////////////////////////////////////////////////////////////
    // editions-style usage (addTokenUris(string[]) -> ALL entries)
    /////////////////////////////////////////////////////////////////////

    function test_editions_sharedUris_beforeAndAfterMint() public {
        // shared uris can be added before anything is minted (no event without tokens)
        vm.recordLogs();
        c.addTokenUris(_strs("e0", "e1"));
        Vm.Log[] memory logs = vm.getRecordedLogs();
        for (uint256 i = 0; i < logs.length; i++) {
            assertTrue(logs[i].topics[0] != BatchMetadataUpdate.selector);
        }

        c.mint(address(this), "e0");
        c.batchMint(address(this), 2, "batch");
        address[] memory recipients = new address[](2);
        recipients[0] = address(1);
        recipients[1] = address(2);
        c.airdrop(recipients, "air");
        c.setApprovedMintContracts(recipients, true);
        vm.prank(address(1));
        c.externalMint(address(this), "ext");

        vm.expectEmit(true, true, true, true);
        emit BatchMetadataUpdate(1, 6);
        c.addTokenUris(_strs("e2"));

        string[6] memory mints = ["e0", "batch/0", "batch/1", "air/0", "air/1", "ext"];
        for (uint256 id = 1; id <= 6; id++) {
            string[] memory expected = new string[](4);
            expected[0] = mints[id - 1];
            expected[1] = "e0";
            expected[2] = "e1";
            expected[3] = "e2";
            _assertUris(id, expected);
            assertEq(c.tokenURI(id), mints[id - 1]);
        }

        // float -> latest shared uri added after each token was minted
        c.setUnpinnedFloatState(true);
        c.mint(address(this), "late");
        for (uint256 id = 1; id <= 6; id++) {
            assertEq(c.tokenURI(id), "e2");
            (uint256 index,,) = c.tokenURIs(id);
            assertEq(index, 3);
        }
        // token 7 is covered by every shared uri, but all of them predate it -> mint uri
        string[] memory late = new string[](4);
        late[0] = "late";
        late[1] = "e0";
        late[2] = "e1";
        late[3] = "e2";
        _assertUris(7, late);
        assertEq(c.tokenURI(7), "late");
        (uint256 lateIndex,,) = c.tokenURIs(7);
        assertEq(lateIndex, 0);

        // pin a shared uri
        c.pinTokenURI(7, 1);
        assertEq(c.tokenURI(7), "e0");
        c.addTokenUris(_strs("e3"));
        assertEq(c.tokenURI(7), "e0");
        assertEq(c.tokenURI(6), "e3");
        // once unpinned, token 7 floats to the shared uri added after its mint
        c.unpinTokenURI(7);
        assertEq(c.tokenURI(7), "e3");
        (lateIndex,,) = c.tokenURIs(7);
        assertEq(lateIndex, 4);
    }

    function test_addTokenUrisShared_errors() public {
        vm.expectRevert(ERC7160TL.EmptyTokenURIs.selector);
        c.addTokenUris(new string[](0));
        vm.expectRevert(ERC7160TL.EmptyTokenURI.selector);
        c.addTokenUris(_strs("ok", ""));
        vm.expectRevert(ERC7160TL.EmptyTokenURI.selector);
        c.addCollectionUri("");
    }

    function test_float_ownEntryAfterPreMintSharedUris() public {
        c.addTokenUris(_strs("e0"));
        c.addCollectionUri("col");
        c.setUnpinnedFloatState(true);
        c.mint(address(this), "m1");
        assertEq(c.tokenURI(1), "m1");
        // an own entry added after mint is the latest
        c.addTokenUris(1, _strs("own"));
        assertEq(c.tokenURI(1), "own");
        (uint256 index, string[] memory u,) = c.tokenURIs(1);
        assertEq(u.length, 4);
        assertEq(u[3], "own");
        assertEq(index, 3);
        // a group entry is always added after mint
        c.mint(address(this), "m2");
        c.addFolderUri(_ids(1, 2), "f");
        assertEq(c.tokenURI(1), "f/1");
        assertEq(c.tokenURI(2), "f/2");
        // float off -> mint uri
        c.setUnpinnedFloatState(false);
        assertEq(c.tokenURI(2), "m2");
        (index,,) = c.tokenURIs(2);
        assertEq(index, 0);
    }

    function test_writers_accessControl(address user) public {
        vm.assume(user != address(this) && user != address(0));
        c.mint(address(this), "m");
        address[] memory users = new address[](1);
        users[0] = user;

        bytes memory notAdmin =
            abi.encodeWithSelector(OwnableAccessControlUpgradeable.NotRoleOrOwner.selector, c.ADMIN_ROLE());

        vm.startPrank(user);
        vm.expectRevert(notAdmin);
        c.addTokenUris(_strs("x"));
        vm.expectRevert(notAdmin);
        c.addCollectionUri("x");
        vm.expectRevert(notAdmin);
        c.addFolderUri(_ids(1), "x");
        vm.expectRevert(ERC7160TL.NotOwnerAdminOrMintContract.selector);
        c.addTokenUris(_ids(1), "x");
        vm.stopPrank();

        // approved mint contract can add own entries but not shared entries
        c.setApprovedMintContracts(users, true);
        vm.startPrank(user);
        vm.expectRevert(notAdmin);
        c.addTokenUris(_strs("x"));
        vm.expectRevert(notAdmin);
        c.addCollectionUri("x");
        vm.expectRevert(notAdmin);
        c.addFolderUri(_ids(1), "x");
        c.addTokenUris(_ids(1), "x");
        vm.stopPrank();
        c.setApprovedMintContracts(users, false);

        // admin can add everything
        c.setRole(c.ADMIN_ROLE(), users, true);
        vm.startPrank(user);
        c.addTokenUris(_strs("y"));
        c.addCollectionUri("y");
        c.addFolderUri(_ids(1), "y");
        c.addTokenUris(_ids(1), "y");
        vm.stopPrank();
        assertEq(_uris(1).length, 6);
    }

    /////////////////////////////////////////////////////////////////////
    // appendId (folder) entries
    /////////////////////////////////////////////////////////////////////

    function test_addCollectionUri_appendsTokenId() public {
        c.mint(address(this), "m1");
        c.batchMint(address(this), 3, "b"); // 2-4
        vm.expectEmit(true, true, true, true);
        emit SharedUriAdded(0, SCOPE_ALL, APPEND_TOKEN_ID);
        vm.expectEmit(true, true, true, true);
        emit BatchMetadataUpdate(1, 4);
        c.addCollectionUri("ar://folder");
        c.mint(address(this), "m5"); // future tokens are covered too
        for (uint256 id = 1; id <= 5; id++) {
            assertEq(_uris(id)[1], _folder("ar://folder", id));
        }
        // floating: the folder predates token 5, so token 5 keeps its mint uri
        c.setUnpinnedFloatState(true);
        assertEq(c.tokenURI(4), "ar://folder/4");
        assertEq(c.tokenURI(5), "m5");
    }

    /////////////////////////////////////////////////////////////////////
    // SET / RANGE coverage
    /////////////////////////////////////////////////////////////////////

    function test_set_coverage_acrossBitmapWords() public {
        c.batchMint(address(this), 600, "b");
        uint256[] memory ids = _ids(513, 1, 300);
        vm.expectEmit(true, true, true, true);
        emit SharedUriAdded(0, SCOPE_SET, APPEND_TOKEN_ID);
        for (uint256 i = 0; i < 3; i++) {
            vm.expectEmit(true, true, true, true);
            emit MetadataUpdate(ids[i]);
        }
        c.addFolderUri(ids, "set");
        assertEq(_uris(1)[1], "set/1");
        assertEq(_uris(300)[1], "set/300");
        assertEq(_uris(513)[1], "set/513");
        assertEq(_uris(2).length, 1);
        assertEq(_uris(256).length, 1);
        assertEq(_uris(512).length, 1);
        assertEq(_uris(514).length, 1);
    }

    function test_set_duplicateIds_coverOnce() public {
        c.batchMint(address(this), 5, "b");
        c.addFolderUri(_ids(3, 3, 5), "set");
        string[] memory u = _uris(3);
        assertEq(u.length, 2);
        assertEq(u[1], "set/3");
        assertEq(_uris(5)[1], "set/5");
        assertEq(_uris(4).length, 1);
    }

    function test_addTokenUris_duplicateIds_ownEntryPerPosition() public {
        c.batchMint(address(this), 5, "b");
        vm.recordLogs();
        c.addTokenUris(_ids(3, 3, 5), "dup");
        Vm.Log[] memory logs = vm.getRecordedLogs();
        for (uint256 i = 0; i < logs.length; i++) {
            assertTrue(logs[i].topics[0] != SharedUriAdded.selector);
        }
        string[] memory u = _uris(3);
        assertEq(u.length, 3);
        assertEq(u[1], "dup/0");
        assertEq(u[2], "dup/1");
        assertEq(_uris(5)[1], "dup/2");
        assertEq(_uris(4).length, 1);
    }

    function _fourToSeven() internal pure returns (uint256[] memory ids) {
        ids = new uint256[](4);
        for (uint256 i = 0; i < 4; i++) {
            ids[i] = 4 + i; // 4..7
        }
    }

    function test_range_folderIndex_coverage_and_event() public {
        c.batchMint(address(this), 10, "b");
        vm.expectEmit(true, true, true, true);
        emit SharedUriAdded(0, SCOPE_RANGE, APPEND_INDEX);
        vm.expectEmit(true, true, true, true);
        emit BatchMetadataUpdate(4, 7);
        c.addTokenUris(_fourToSeven(), "range");
        for (uint256 id = 1; id <= 10; id++) {
            string[] memory u = _uris(id);
            if (id >= 4 && id <= 7) {
                assertEq(u.length, 2);
                assertEq(u[1], _folder("range", id - 4)); // folder index, same as earlier versions
            } else {
                assertEq(u.length, 1);
            }
        }
    }

    function test_range_folderTokenId_coverage_and_event() public {
        c.batchMint(address(this), 10, "b");
        vm.expectEmit(true, true, true, true);
        emit SharedUriAdded(0, SCOPE_RANGE, APPEND_TOKEN_ID);
        vm.expectEmit(true, true, true, true);
        emit BatchMetadataUpdate(4, 7);
        c.addFolderUri(_fourToSeven(), "range");
        for (uint256 id = 1; id <= 10; id++) {
            string[] memory u = _uris(id);
            if (id >= 4 && id <= 7) {
                assertEq(u.length, 2);
                assertEq(u[1], _folder("range", id));
            } else {
                assertEq(u.length, 1);
            }
        }
    }

    function test_addTokenUris_sameUrisFromEveryPath() public {
        // owner/admin + consecutive ids -> one RANGE entry; mint contract or non-consecutive ids -> own entries.
        // Each token gets baseUri/<position in tokenIds> either way.
        c.batchMint(address(this), 10, "b");
        address[] memory minters = new address[](1);
        minters[0] = address(0xBEEF);
        c.setApprovedMintContracts(minters, true);

        c.addTokenUris(_fourToSeven(), "owner");
        vm.recordLogs();
        vm.prank(address(0xBEEF));
        c.addTokenUris(_fourToSeven(), "minter");
        Vm.Log[] memory logs = vm.getRecordedLogs();
        uint256 updates = 0;
        for (uint256 i = 0; i < logs.length; i++) {
            assertTrue(logs[i].topics[0] != SharedUriAdded.selector);
            if (logs[i].topics[0] == MetadataUpdate.selector) updates++;
        }
        assertEq(updates, 4);
        c.addTokenUris(_ids(7, 5, 4), "unordered");

        for (uint256 id = 4; id <= 7; id++) {
            string[] memory u = _uris(id);
            assertEq(u[1], _folder("owner", id - 4));
            assertEq(u[2], _folder("minter", id - 4));
        }
        assertEq(_uris(7)[3], "unordered/0");
        assertEq(_uris(5)[3], "unordered/1");
        assertEq(_uris(4)[3], "unordered/2");
        assertEq(_uris(6).length, 3);

        // single id -> baseUri/0, same as earlier versions
        c.addTokenUris(_ids(6), "single");
        assertEq(_uris(6)[3], "single/0");
    }

    function test_multiId_errors() public {
        c.mint(address(this), "m");
        vm.expectRevert(ERC7160TL.TokenDoesntExist.selector);
        c.addTokenUris(_ids(1, 2), "x");
        vm.expectRevert(ERC7160TL.TokenDoesntExist.selector);
        c.addTokenUris(_ids(0, 1), "x");
        vm.expectRevert(ERC7160TL.TokenDoesntExist.selector);
        c.addTokenUris(_ids(type(uint256).max, 0), "x");
        vm.expectRevert(ERC7160TL.TokenDoesntExist.selector);
        c.addTokenUris(_ids(type(uint256).max - 1, type(uint256).max), "x");
        vm.expectRevert(ERC7160TL.NoTokensSpecified.selector);
        c.addTokenUris(new uint256[](0), "x");
        vm.expectRevert(ERC7160TL.EmptyTokenURI.selector);
        c.addTokenUris(_ids(1), "");

        vm.expectRevert(ERC7160TL.TokenDoesntExist.selector);
        c.addFolderUri(_ids(1, 2), "x");
        vm.expectRevert(ERC7160TL.TokenDoesntExist.selector);
        c.addFolderUri(_ids(0), "x");
        vm.expectRevert(ERC7160TL.NoTokensSpecified.selector);
        c.addFolderUri(new uint256[](0), "x");
        vm.expectRevert(ERC7160TL.EmptyTokenURI.selector);
        c.addFolderUri(_ids(1), "");
    }

    /////////////////////////////////////////////////////////////////////
    // chronological merge + stable pins
    /////////////////////////////////////////////////////////////////////

    function test_mixedOrdering_explicit() public {
        c.mint(address(this), "m1"); // 1
        c.mint(address(this), "m2"); // 2
        c.addTokenUris(1, _strs("own1a")); //            token 1: own
        c.addTokenUris(_strs("all0")); //               shared 0: ALL
        c.addTokenUris(2, _strs("own2a")); //            token 2: own
        c.addTokenUris(_ids(1, 2), "range"); //         shared 1: RANGE 1-2 (folder index)
        c.addTokenUris(1, _strs("own1b")); //            token 1: own
        c.addCollectionUri("col"); //                   shared 2: ALL folder

        string[] memory e1 = new string[](6);
        e1[0] = "m1";
        e1[1] = "own1a";
        e1[2] = "all0";
        e1[3] = "range/0";
        e1[4] = "own1b";
        e1[5] = "col/1";
        _assertUris(1, e1);

        string[] memory e2 = new string[](5);
        e2[0] = "m2";
        e2[1] = "all0";
        e2[2] = "own2a";
        e2[3] = "range/1";
        e2[4] = "col/2";
        _assertUris(2, e2);

        // pin token 1 to a shared entry (index 3) and token 2 to an own entry (index 2)
        vm.expectEmit(true, true, true, true);
        emit TokenUriPinned(1, 3);
        c.pinTokenURI(1, 3);
        c.pinTokenURI(2, 2);

        // more appends of every kind
        c.addTokenUris(2, _strs("own2b"));
        c.addTokenUris(_strs("all1"));
        c.addTokenUris(1, _strs("own1c"));

        (uint256 index, string[] memory u, bool pinned) = c.tokenURIs(1);
        assertTrue(pinned);
        assertEq(index, 3);
        assertEq(u[3], "range/0");
        assertEq(u.length, 8);
        assertEq(u[6], "all1");
        assertEq(u[7], "own1c");
        assertEq(c.tokenURI(1), "range/0");

        (index, u, pinned) = c.tokenURIs(2);
        assertEq(index, 2);
        assertEq(u[2], "own2a");
        assertEq(u[5], "own2b");
        assertEq(u[6], "all1");
        assertEq(c.tokenURI(2), "own2a");

        // unpin + float -> latest; float picks shared if it is newer than the last own entry
        c.unpinTokenURI(1);
        c.unpinTokenURI(2);
        c.setUnpinnedFloatState(true);
        assertEq(c.tokenURI(1), "own1c");
        assertEq(c.tokenURI(2), "all1");
        (index,,) = c.tokenURIs(2);
        assertEq(index, 6);

        // pin index 0 (mint uri)
        c.pinTokenURI(2, 0);
        assertEq(c.tokenURI(2), "m2");
        (index,,) = c.tokenURIs(2);
        assertEq(index, 0);
    }

    function test_pin_invalidIndex() public {
        c.mint(address(this), "m1");
        c.mint(address(this), "m2");
        c.addTokenUris(_ids(2), "own2");
        c.addFolderUri(_ids(1, 2, 2), "set"); // SET covering 1, 2
        c.addFolderUri(_ids(2, 2), "set2"); // SET covering only 2
        assertEq(_uris(1).length, 2);
        c.pinTokenURI(1, 1);
        vm.expectRevert(ERC7160TL.InvalidTokenURIIndex.selector);
        c.pinTokenURI(1, 2);
        c.pinTokenURI(2, 3);
        assertEq(c.tokenURI(2), "set2/2");
        vm.expectRevert(ERC7160TL.InvalidTokenURIIndex.selector);
        c.pinTokenURI(2, 4);
    }

    /// @dev Random sequence of own / SET / RANGE / ALL / ALL-folder appends checked against a simple model:
    ///      each append adds to the end of every covered token's list, so the model is just append-in-order
    function test_fuzz_mixedOrdering_matchesModel(uint256 seed, uint8 numOps) public {
        numOps = uint8(bound(numOps, 1, 40));
        c.mint(address(this), "m1"); // 1
        c.batchMint(address(this), 3, "b"); // 2, 3, 4
        c.mint(address(this), "m5"); // 5

        string[][] memory model = new string[][](6);
        uint256[] memory counts = new uint256[](6);
        for (uint256 t = 1; t <= 5; t++) {
            model[t] = new string[](numOps + 1);
            counts[t] = 1;
        }
        model[1][0] = "m1";
        model[2][0] = "b/0";
        model[3][0] = "b/1";
        model[4][0] = "b/2";
        model[5][0] = "m5";

        uint256 pinnedToken;
        uint256 pinnedIndex;
        string memory pinnedUri;

        for (uint256 op = 0; op < numOps; op++) {
            uint256 r = uint256(keccak256(abi.encode(seed, op)));
            string memory u = string(abi.encodePacked("u", op.toString()));
            uint256 kind = r % 5;
            if (kind == 0) {
                uint256 t = 1 + ((r >> 8) % 5);
                c.addTokenUris(t, _strs(u));
                model[t][counts[t]++] = u;
            } else if (kind == 1 || kind == 2) {
                // any set or a consecutive range of ids, through addTokenUris (folder index) or addFolderUri (token id)
                bool byTokenId = (r >> 30) & 1 == 1;
                uint256 n;
                uint256[] memory tmp = new uint256[](5);
                if (kind == 1) {
                    for (uint256 t = 1; t <= 5; t++) {
                        if ((r >> (16 + t)) & 1 == 1) tmp[n++] = t;
                    }
                } else {
                    uint256 from = 1 + ((r >> 8) % 4);
                    uint256 to = from + 1 + ((r >> 16) % (5 - from));
                    for (uint256 t = from; t <= to; t++) {
                        tmp[n++] = t;
                    }
                }
                if (n < 2) continue;
                uint256[] memory ids = new uint256[](n);
                for (uint256 i = 0; i < n; i++) {
                    ids[i] = tmp[i];
                    model[tmp[i]][counts[tmp[i]]++] = _folder(u, byTokenId ? tmp[i] : i);
                }
                if (byTokenId) c.addFolderUri(ids, u);
                else c.addTokenUris(ids, u);
            } else if (kind == 3) {
                c.addTokenUris(_strs(u));
                for (uint256 t = 1; t <= 5; t++) {
                    model[t][counts[t]++] = u;
                }
            } else {
                c.addCollectionUri(u);
                for (uint256 t = 1; t <= 5; t++) {
                    model[t][counts[t]++] = _folder(u, t);
                }
            }

            // pin something halfway through and keep checking it never moves
            if (op == numOps / 2 && pinnedToken == 0) {
                pinnedToken = 1 + ((r >> 40) % 5);
                pinnedIndex = (r >> 48) % counts[pinnedToken];
                pinnedUri = model[pinnedToken][pinnedIndex];
                c.pinTokenURI(pinnedToken, pinnedIndex);
            }
        }

        c.setUnpinnedFloatState(true);
        for (uint256 t = 1; t <= 5; t++) {
            (uint256 index, string[] memory got, bool pinned) = c.tokenURIs(t);
            assertEq(got.length, counts[t]);
            for (uint256 i = 0; i < counts[t]; i++) {
                assertEq(got[i], model[t][i]);
            }
            if (t == pinnedToken) {
                assertTrue(pinned);
                assertEq(index, pinnedIndex);
                assertEq(c.tokenURI(t), pinnedUri);
            } else {
                assertFalse(pinned);
                assertEq(index, counts[t] - 1);
                assertEq(c.tokenURI(t), model[t][counts[t] - 1]);
            }
        }
    }

    /////////////////////////////////////////////////////////////////////
    // updates (#66)
    /////////////////////////////////////////////////////////////////////

    function _setupForUpdates() internal {
        c.mint(address(this), "m1"); // 1
        c.batchMint(address(this), 2, "b"); // 2, 3
        c.addTokenUris(1, _strs("own1")); //        1: [m1, own1]
        c.addTokenUris(_strs("all0")); //          all: + all0
        c.addTokenUris(1, _strs("own1b")); //       1: + own1b
        c.addTokenUris(_ids(2, 3), "range"); //    2,3: + range/(x - 2)
        c.addFolderUri(_ids(1, 3), "set"); //      1,3: + set/x
    }

    function test_updateTokenUri_ownEntries() public {
        _setupForUpdates();
        c.pinTokenURI(1, 3); // own1b
        vm.expectEmit(true, true, true, true);
        emit MetadataUpdate(1);
        c.updateTokenUri(1, 3, "own1b-fixed");
        assertEq(c.tokenURI(1), "own1b-fixed");
        (uint256 index, string[] memory u,) = c.tokenURIs(1);
        assertEq(index, 3);
        assertEq(u[1], "own1");
        assertEq(u[3], "own1b-fixed");

        // index 0 keeps its current behavior (mint uri, incl. batch minted tokens)
        c.updateTokenUri(1, 0, "m1-fixed");
        c.updateTokenUri(2, 0, "b0-fixed");
        assertEq(_uris(1)[0], "m1-fixed");
        assertEq(_uris(2)[0], "b0-fixed");
        assertEq(_uris(3)[0], "b/1");
    }

    function test_updateTokenUri_errors() public {
        _setupForUpdates();
        vm.expectRevert(ERC7160TL.CannotUpdateSharedURI.selector);
        c.updateTokenUri(1, 2, "x"); // all0
        vm.expectRevert(ERC7160TL.CannotUpdateSharedURI.selector);
        c.updateTokenUri(1, 4, "x"); // set/1
        vm.expectRevert(ERC7160TL.CannotUpdateSharedURI.selector);
        c.updateTokenUri(2, 2, "x"); // range/2
        vm.expectRevert(ERC7160TL.InvalidTokenURIIndex.selector);
        c.updateTokenUri(1, 5, "x");
        vm.expectRevert(ERC7160TL.InvalidTokenURIIndex.selector);
        c.updateTokenUri(2, 3, "x");
        vm.expectRevert(ERC7160TL.TokenDoesntExist.selector);
        c.updateTokenUri(4, 0, "x");
        vm.expectRevert(ERC7160TL.EmptyTokenURI.selector);
        c.updateTokenUri(1, 1, "");
    }

    function test_updateSharedUri_eventsAndScope() public {
        _setupForUpdates();
        c.pinTokenURI(3, 3); // set/3
        // ALL -> whole collection
        vm.expectEmit(true, true, true, true);
        emit BatchMetadataUpdate(1, 3);
        c.updateSharedUri(0, "all0-fixed");
        // RANGE -> its range
        vm.expectEmit(true, true, true, true);
        emit BatchMetadataUpdate(2, 3);
        c.updateSharedUri(1, "range-fixed");
        // SET -> whole collection (sets aren't enumerable cheaply)
        vm.expectEmit(true, true, true, true);
        emit BatchMetadataUpdate(1, 3);
        c.updateSharedUri(2, "set-fixed");

        assertEq(_uris(1)[2], "all0-fixed");
        assertEq(_uris(2)[2], "range-fixed/0");
        assertEq(_uris(3)[2], "range-fixed/1");
        assertEq(c.tokenURI(3), "set-fixed/3");
        assertEq(_uris(1)[4], "set-fixed/1");
        assertEq(_uris(2).length, 3); // coverage unchanged

        vm.expectRevert(ERC7160TL.SharedURIDoesntExist.selector);
        c.updateSharedUri(3, "x");
        vm.expectRevert(ERC7160TL.EmptyTokenURI.selector);
        c.updateSharedUri(0, "");
    }

    function test_updates_accessControl(address user) public {
        vm.assume(user != address(this) && user != address(0));
        _setupForUpdates();
        address[] memory users = new address[](1);
        users[0] = user;
        bytes memory err =
            abi.encodeWithSelector(OwnableAccessControlUpgradeable.NotRoleOrOwner.selector, c.ADMIN_ROLE());

        vm.prank(user);
        vm.expectRevert(err);
        c.updateTokenUri(1, 1, "x");
        vm.prank(user);
        vm.expectRevert(err);
        c.updateSharedUri(0, "x");

        // approved mint contracts can add but not update
        c.setApprovedMintContracts(users, true);
        vm.prank(user);
        vm.expectRevert(err);
        c.updateTokenUri(1, 1, "x");
        vm.prank(user);
        vm.expectRevert(err);
        c.updateSharedUri(0, "x");
        c.setApprovedMintContracts(users, false);

        // token owner can't update
        c.transferFrom(address(this), user, 1);
        vm.prank(user);
        vm.expectRevert(err);
        c.updateTokenUri(1, 1, "x");

        // admin can
        c.setRole(c.ADMIN_ROLE(), users, true);
        vm.startPrank(user);
        c.updateTokenUri(1, 1, "admin");
        c.updateSharedUri(0, "admin-all");
        vm.stopPrank();
        assertEq(_uris(1)[1], "admin");
        assertEq(_uris(1)[2], "admin-all");
    }

    /////////////////////////////////////////////////////////////////////
    // caps
    /////////////////////////////////////////////////////////////////////

    function test_cap_tokenUris() public {
        c.mint(address(this), "m");
        c.mint(address(this), "m2");
        uint256 max = c.MAX_TOKEN_URIS();
        for (uint256 i = 0; i < max; i++) {
            c.addTokenUris(_ids(1), "x");
        }
        assertEq(_uris(1).length, max + 1);
        vm.expectRevert(ERC7160TL.TooManyTokenURIs.selector);
        c.addTokenUris(_ids(1), "x");
        // other tokens and shared entries are unaffected
        c.addTokenUris(_ids(2), "y");
        c.addTokenUris(_strs("all"));
        assertEq(_uris(1).length, max + 2);
        c.pinTokenURI(1, max);
        assertEq(c.tokenURI(1), "x/0");
        c.setUnpinnedFloatState(true);
        c.unpinTokenURI(1);
        assertEq(c.tokenURI(1), "all");
    }

    function test_cap_collectionUris() public {
        c.mint(address(this), "m");
        c.mint(address(this), "m2");
        uint256 max = c.MAX_COLLECTION_URIS();
        string[] memory batch = new string[](100);
        for (uint256 i = 0; i < 100; i++) {
            batch[i] = "s";
        }
        for (uint256 i = 0; i < max / 100; i++) {
            c.addTokenUris(batch);
        }
        assertEq(_uris(1).length, max + 1);
        vm.expectRevert(ERC7160TL.TooManyCollectionURIs.selector);
        c.addTokenUris(_strs("x"));
        vm.expectRevert(ERC7160TL.TooManyCollectionURIs.selector);
        c.addCollectionUri("x");
        // token group entries have their own cap
        c.addTokenUris(_ids(1, 2), "range");
        c.addFolderUri(_ids(2), "folder");
        // own entries still work
        c.addTokenUris(_ids(1), "own");
        c.setUnpinnedFloatState(true);
        assertEq(c.tokenURI(1), "own/0");
        assertEq(c.tokenURI(2), "folder/2");
        assertEq(_uris(1).length, max + 3);
    }

    function test_cap_tokenGroupUris() public {
        c.mint(address(this), "m");
        c.mint(address(this), "m2");
        uint256 max = c.MAX_TOKEN_GROUP_URIS();
        for (uint256 i = 0; i < max; i++) {
            if (i % 2 == 0) c.addFolderUri(_ids(2, 1), "set");
            else c.addTokenUris(_ids(1, 2), "range");
        }
        assertEq(_uris(1).length, max + 1);
        vm.expectRevert(ERC7160TL.TooManyTokenGroupURIs.selector);
        c.addFolderUri(_ids(1, 2), "x");
        vm.expectRevert(ERC7160TL.TooManyTokenGroupURIs.selector);
        c.addTokenUris(_ids(1, 2), "x");
        // collection entries have their own cap
        c.addCollectionUri("col");
        c.addTokenUris(_strs("all"));
        // approved mint contracts only add own entries, so they aren't affected
        address[] memory minters = new address[](1);
        minters[0] = address(0xBEEF);
        c.setApprovedMintContracts(minters, true);
        vm.prank(address(0xBEEF));
        c.addTokenUris(_ids(1, 2), "minter");
        c.setUnpinnedFloatState(true);
        assertEq(c.tokenURI(1), "minter/0");
        assertEq(c.tokenURI(2), "minter/1");
        assertEq(_uris(1).length, max + 4);
    }

    function test_cap_collectionUris_batchRevertsAtomically() public {
        uint256 max = c.MAX_COLLECTION_URIS();
        string[] memory batch = new string[](max + 1);
        for (uint256 i = 0; i < max + 1; i++) {
            batch[i] = "s";
        }
        vm.expectRevert(ERC7160TL.TooManyCollectionURIs.selector);
        c.addTokenUris(batch);
    }

    /////////////////////////////////////////////////////////////////////
    // ported from v4.2.0-mode tests: counters + batch lookup
    /////////////////////////////////////////////////////////////////////

    function test_totalMinted_totalBurned() public {
        c.mint(address(this), "uri");
        c.batchMint(address(this), 2, "batch");
        c.burn(3);
        assertEq(c.totalMinted(), 3);
        assertEq(c.totalBurned(), 1);
        assertEq(c.totalSupply(), 2);
    }

    function test_batchLookup() public {
        for (uint256 b = 0; b < 20; b++) {
            c.batchMint(address(uint160(100 + b)), 3, "batch");
            c.mint(address(this), "single");
        }
        for (uint256 b = 0; b < 20; b++) {
            uint256 first = b * 4 + 1;
            for (uint256 k = 0; k < 3; k++) {
                assertEq(c.ownerOf(first + k), address(uint160(100 + b)));
                assertEq(c.tokenURI(first + k), string(abi.encodePacked("batch/", k.toString())));
            }
            assertEq(c.tokenURI(first + 3), "single");
        }
    }

    /////////////////////////////////////////////////////////////////////
    // addTokenUris(uint256 tokenId, string[] uris)
    /////////////////////////////////////////////////////////////////////

    function _five() internal pure returns (string[] memory u) {
        u = new string[](5);
        for (uint256 i = 0; i < 5; i++) {
            u[i] = string(abi.encodePacked("batch", vm.toString(i)));
        }
    }

    function test_batchOwn_appendsInOrder_asIs_singleEvent() public {
        c.mint(address(this), "m1");
        c.mint(address(this), "m2");
        vm.recordLogs();
        c.addTokenUris(1, _five());
        Vm.Log[] memory logs = vm.getRecordedLogs();
        uint256 updates = 0;
        for (uint256 i = 0; i < logs.length; i++) {
            if (logs[i].topics[0] == MetadataUpdate.selector) updates++;
        }
        assertEq(updates, 1);
        vm.expectEmit(true, true, true, true);
        emit MetadataUpdate(1);
        c.addTokenUris(1, _strs("again"));

        string[] memory u = _uris(1);
        assertEq(u.length, 7);
        assertEq(u[1], "batch0");
        assertEq(u[5], "batch4");
        assertEq(u[6], "again");
        assertEq(_uris(2).length, 1);
    }

    function test_batchOwn_mixedWithShared_orderAndPinStability() public {
        c.mint(address(this), "m1");
        c.mint(address(this), "m2");
        c.addTokenUris(_strs("all0")); //          shared 0
        c.addTokenUris(1, _five()); //             own 0..4, recorded len 1
        c.addTokenUris(_ids(1, 2), "range"); //    shared 1 (folder index)
        c.addTokenUris(1, _strs("own5", "own6")); // own 5,6 recorded len 2
        c.addCollectionUri("col"); //              shared 2

        string[] memory e = new string[](11);
        e[0] = "m1";
        e[1] = "all0";
        e[2] = "batch0";
        e[3] = "batch1";
        e[4] = "batch2";
        e[5] = "batch3";
        e[6] = "batch4";
        e[7] = "range/0";
        e[8] = "own5";
        e[9] = "own6";
        e[10] = "col/1";
        _assertUris(1, e);
        assertEq(_uris(2).length, 4);

        // pin a batch-own entry and a later own entry
        c.pinTokenURI(1, 4);
        assertEq(c.tokenURI(1), "batch2");
        c.pinTokenURI(2, 2); // range/1

        // later appends of every kind
        c.addTokenUris(1, _five());
        c.addTokenUris(_strs("all1"));
        c.addTokenUris(_ids(1), "ownLater");

        (uint256 index, string[] memory u, bool pinned) = c.tokenURIs(1);
        assertTrue(pinned);
        assertEq(index, 4);
        assertEq(u[4], "batch2");
        assertEq(u.length, 18);
        assertEq(u[11], "batch0");
        assertEq(u[15], "batch4");
        assertEq(u[16], "all1");
        assertEq(u[17], "ownLater/0");
        assertEq(c.tokenURI(1), "batch2");
        assertEq(c.tokenURI(2), "range/1");

        // update one of the batch's own entries in place
        c.updateTokenUri(1, 5, "batch3-fixed");
        assertEq(_uris(1)[5], "batch3-fixed");
        assertEq(c.tokenURI(1), "batch2");

        // float -> latest own entry
        c.unpinTokenURI(1);
        c.setUnpinnedFloatState(true);
        assertEq(c.tokenURI(1), "ownLater/0");
    }

    function test_batchOwn_capBoundary() public {
        c.mint(address(this), "m");
        uint256 max = c.MAX_TOKEN_URIS();
        string[] memory many = new string[](max - 1);
        for (uint256 i = 0; i < max - 1; i++) {
            many[i] = "x";
        }
        c.addTokenUris(1, many); // max - 1 own entries
        // 2 more would exceed the cap
        vm.expectRevert(ERC7160TL.TooManyTokenURIs.selector);
        c.addTokenUris(1, _strs("a", "b"));
        assertEq(_uris(1).length, max); // atomic: nothing added
        // exactly reaching the cap is fine
        c.addTokenUris(1, _strs("a"));
        assertEq(_uris(1).length, max + 1);
        vm.expectRevert(ERC7160TL.TooManyTokenURIs.selector);
        c.addTokenUris(1, _strs("b"));
        // single-id path hits the same cap
        vm.expectRevert(ERC7160TL.TooManyTokenURIs.selector);
        c.addTokenUris(_ids(1), "b");
        string[] memory whole = new string[](max + 1);
        for (uint256 i = 0; i <= max; i++) {
            whole[i] = "x";
        }
        c.mint(address(this), "m2");
        vm.expectRevert(ERC7160TL.TooManyTokenURIs.selector);
        c.addTokenUris(2, whole);
        // shared entries don't count toward the own cap
        c.addTokenUris(_strs("all"));
        assertEq(_uris(1).length, max + 2);
    }

    function test_batchOwn_emptyInputsAndExistence() public {
        vm.expectRevert(ERC7160TL.EmptyTokenURIs.selector);
        c.addTokenUris(1, new string[](0));
        vm.expectRevert(ERC7160TL.TokenDoesntExist.selector);
        c.addTokenUris(1, _five());
        c.mint(address(this), "m");
        vm.expectRevert(ERC7160TL.EmptyTokenURI.selector);
        c.addTokenUris(1, _strs("ok", ""));
        assertEq(_uris(1).length, 1);
        // burned token: same as the single-id own-entry path
        c.burn(1);
        vm.expectRevert(ERC7160TL.TokenDoesntExist.selector);
        c.addTokenUris(1, _five());
        vm.expectRevert(ERC7160TL.TokenDoesntExist.selector);
        c.addTokenUris(_ids(1), "x");
    }

    function test_batchOwn_accessControl(address user) public {
        vm.assume(user != address(this) && user != address(0));
        c.mint(user, "m");
        address[] memory users = new address[](1);
        users[0] = user;

        // token owner can't add
        vm.prank(user);
        vm.expectRevert(ERC7160TL.NotOwnerAdminOrMintContract.selector);
        c.addTokenUris(1, _five());

        c.setApprovedMintContracts(users, true);
        vm.prank(user);
        c.addTokenUris(1, _five());
        c.setApprovedMintContracts(users, false);

        c.setRole(c.ADMIN_ROLE(), users, true);
        vm.prank(user);
        c.addTokenUris(1, _five());
        c.setRole(c.ADMIN_ROLE(), users, false);

        c.addTokenUris(1, _five());
        assertEq(_uris(1).length, 16);
    }
}

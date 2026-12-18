// SPDX-License-Identifier: MIT
pragma solidity ^0.8.22;

/// @title IERC7160TL.sol
/// @notice Interface for the TL-specific multi-metadata writes of ERC7160TL
/// @dev Interface id = 0x620380f9
/// @dev Complements the standard IERC7160 (0x06e1bc5b), which covers reads, pinning, and unpinning
/// @author mpeyfuss
/// @custom:version 4.2.0
interface IERC7160TL {
    /////////////////////////////////////////////////////////////////////
    // Events
    /////////////////////////////////////////////////////////////////////

    /// @dev Event emitted when an entry is appended to the shared metadata log
    /// @dev scope: 0 = ALL, 1 = RANGE, 2 = SET.
    ///      appendMode: 0 = uri as-is, 1 = uri/tokenId, 2 = uri/(tokenId - first token id of the RANGE)
    event SharedUriAdded(uint256 indexed entryId, uint8 scope, uint8 appendMode);

    /////////////////////////////////////////////////////////////////////
    // Functions
    /////////////////////////////////////////////////////////////////////

    /// @notice Function to add token uris from a folder
    /// @dev The token at position i in `tokenIds` gets the uri baseUri/i (its folder index), so file names in the folder
    ///      start at 0 and follow the order of `tokenIds`. This matches the behavior of earlier versions.
    ///      When the owner or an admin passes consecutive ascending token ids, the uris are stored as ONE shared RANGE
    ///      entry, which costs the same for any batch size. Otherwise each token gets its own entry.
    /// @dev No trailing slash on the base uri
    /// @dev Must be called by contract owner, admin, or approved mint contract
    /// @param tokenIds Array of token ids that get metadata added to them
    /// @param baseUri The base uri of a folder containing metadata - file names start at 0 and increase monotonically
    function addTokenUris(uint256[] calldata tokenIds, string calldata baseUri) external;

    /// @notice Function to add a folder uri for a group of tokens, where each token resolves to baseUri/tokenId
    /// @dev Appends ONE shared entry. Consecutive ascending token ids are stored as a RANGE, anything else as a SET bitmap.
    ///      Each id only has to have been minted (0 < id <= totalMinted); burned ids don't revert.
    /// @dev Requires owner or admin
    /// @dev No trailing slash on the base uri
    /// @param tokenIds Array of token ids that get the folder uri
    /// @param baseUri The folder base uri
    function addFolderUri(uint256[] calldata tokenIds, string calldata baseUri) external;

    /// @notice Function to add several uris to a single token in one transaction
    /// @dev Appends each uri, as-is, as one of the token's own entries, in order. Emits a single MetadataUpdate
    /// @dev Must be called by contract owner, admin, or approved mint contract
    /// @param tokenId The token id that gets the uris
    /// @param uris Array of uris to append (must be non-empty, and no uri may be empty)
    function addTokenUris(uint256 tokenId, string[] calldata uris) external;

    /// @notice Function to add uris shared by every token (collection-wide, e.g. editions)
    /// @dev Each uri is appended to the shared log as an ALL entry, used as-is.
    ///      ALL entries also cover tokens minted later.
    /// @dev Requires owner or admin
    /// @param tokenUris Array of token uris to add
    function addTokenUris(string[] calldata tokenUris) external;

    /// @notice Function to add a folder uri for every token (each token resolves to baseUri/tokenId)
    /// @dev ALL entries also cover tokens minted later
    /// @dev Requires owner or admin
    /// @dev No trailing slash on the base uri
    /// @param baseUri The folder base uri
    function addCollectionUri(string calldata baseUri) external;

    /// @notice Function to update one of a token's own uris
    /// @dev Requires owner or admin. The index matches tokenURIs. Index 0 is the mint uri.
    ///      Reverts with CannotUpdateSharedURI if the index points to a shared entry (use updateSharedUri).
    /// @param tokenId The token id
    /// @param index The index of the uri to update (as returned by tokenURIs)
    /// @param newUri The new uri
    function updateTokenUri(uint256 tokenId, uint256 index, string calldata newUri) external;

    /// @notice Function to update a shared entry's uri (scope and append mode are unchanged)
    /// @dev Requires owner or admin
    /// @param entryId The shared entry id (see SharedUriAdded)
    /// @param newUri The new uri
    function updateSharedUri(uint256 entryId, string calldata newUri) external;

    /// @notice Function to change the unpinned display state
    /// @dev floating means that the last item in the token's uri list will be returned from `tokenURI`,
    ///      unless that item is a collection-wide entry added before the token was minted (then the mint uri)
    /// @dev if not floating, the first item (the mint uri) is returned
    /// @param float Bool indicating whether to float or not
    function setUnpinnedFloatState(bool float) external;

    /// @notice Function to get the maximum number of own entries a token can have
    function MAX_TOKEN_URIS() external view returns (uint256);

    /// @notice Function to get the maximum number of collection-wide (ALL) entries in the shared metadata log
    function MAX_COLLECTION_URIS() external view returns (uint256);

    /// @notice Function to get the maximum number of token group (RANGE or SET) entries in the shared metadata log
    function MAX_TOKEN_GROUP_URIS() external view returns (uint256);
}

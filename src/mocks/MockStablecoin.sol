// SPDX-License-Identifier: MIT
pragma solidity ^0.8.25;

import { ERC20 } from "@openzeppelin/contracts/token/ERC20/ERC20.sol";

/// @title Local mock stablecoin
/// @notice Six-decimal-compatible ERC-20 fixture used by unit, invariant, and deployment tests.
/// @dev This token has unrestricted minting and must never be used as a production asset.
contract MockStablecoin is ERC20 {
    /// @notice Token decimals fixed at construction time.
    uint8 private immutable tokenDecimals;

    /// @notice Creates a named test token with configurable decimals.
    /// @param name_ ERC-20 name.
    /// @param symbol_ ERC-20 symbol.
    /// @param decimals_ Metadata decimals returned by the fixture.
    constructor(string memory name_, string memory symbol_, uint8 decimals_) ERC20(name_, symbol_) {
        tokenDecimals = decimals_;
    }

    /// @notice Returns the fixture's configured decimals.
    function decimals() public view override returns (uint8) {
        return tokenDecimals;
    }

    /// @notice Mints test funds without access control.
    /// @param account Recipient.
    /// @param amount Amount to mint.
    function mint(address account, uint256 amount) external {
        _mint(account, amount);
    }
}


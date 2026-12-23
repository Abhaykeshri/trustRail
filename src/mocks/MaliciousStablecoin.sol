// SPDX-License-Identifier: MIT
pragma solidity ^0.8.25;

import { ERC20 } from "@openzeppelin/contracts/token/ERC20/ERC20.sol";

/// @title Adversarial token fixtures
/// @notice Deliberately non-conforming ERC-20 behaviors used to test exact accounting defenses.
contract MaliciousStablecoin is ERC20 {
    /// @notice Creates the short-paying outbound token fixture.
    constructor() ERC20("Malicious USD", "mUSD") { }

    /// @notice Reports six decimals, matching the configured test asset.
    function decimals() public pure override returns (uint8) {
        return 6;
    }

    /// @notice Mints adversarial test funds.
    function mint(address account, uint256 amount) external {
        _mint(account, amount);
    }

    /// @notice Transfers one unit less than requested while returning success.
    function transfer(address to, uint256 amount) public override returns (bool) {
        _transfer(_msgSender(), to, amount - 1);
        return true;
    }
}

/// @dev Test-only token that short-pays transferFrom to verify exact inbound accounting.
/// @notice Test-only token that short-pays `transferFrom` to validate inbound delta checks.
contract ShortTransferFromStablecoin is ERC20 {
    constructor() ERC20("Short Transfer USD", "sUSD") { }

    /// @notice Reports six decimals.
    function decimals() public pure override returns (uint8) {
        return 6;
    }

    /// @notice Mints adversarial test funds.
    function mint(address account, uint256 amount) external {
        _mint(account, amount);
    }

    /// @notice Transfers one unit less than requested while returning success.
    function transferFrom(address from, address to, uint256 amount) public override returns (bool) {
        _spendAllowance(from, _msgSender(), amount);
        _transfer(from, to, amount - 1);
        return true;
    }
}


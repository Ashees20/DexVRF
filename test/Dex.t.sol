// SPDX-License-Identifier: MIT

pragma solidity ^0.8.24;

import {Test} from "../lib/forge-std/src/Test.sol";
import {console} from "../lib/forge-std/src/console.sol";

import {
    MockEthTokenContract,
    MockUsdtTokenContract,
    VRFDex
} from "../src/Dex.sol";

import {MockSupraRouter} from "../src/MockVrf.sol";
import {MockDeposit} from "../src/MockDeposit.sol";

contract DexTest is Test {
    MockEthTokenContract public mockEthTokenContract;
    MockUsdtTokenContract public mockUsdtTokenContract;
    VRFDex public vrfDex;

    MockSupraRouter public mockSupraRouter;
    MockDeposit public mockDeposit;
    // address routerAddress = 0x7e0EA6e335EDA42f4c256246f62c6c3DCf4d4908;

    function setUp() public {
        mockEthTokenContract = new MockEthTokenContract();
        mockUsdtTokenContract = new MockUsdtTokenContract();
        mockSupraRouter = new MockSupraRouter();
        mockDeposit = new MockDeposit();
        vrfDex = new VRFDex(
            address(mockEthTokenContract),
            address(mockUsdtTokenContract),
            address(mockSupraRouter),
            address(mockDeposit)
        );
    }

    function test_createLiquidityPool() public {
        address liquidityProvider = 0xD79a0889091D0c2a29A4Dc2f395a0108c69820Cf;
        vm.startPrank(liquidityProvider);

        // creating liquidity pool
        vrfDex.createLiquidityPool(1000, 2000000);
        uint256 k_constantProduct = vrfDex.constantProduct();
        assertEq(k_constantProduct, 2000000000);
        vm.stopPrank();
    }

    function test_addLiquidity() public {
        address liquidityProvider = 0xD79a0889091D0c2a29A4Dc2f395a0108c69820Cf;
        test_createLiquidityPool();
        vm.startPrank(liquidityProvider);
        vrfDex.addLiquidity(1, 2000);
        uint256 k_constantProduct = vrfDex.constantProduct();
        assertEq(k_constantProduct, 2004002000);
        vm.stopPrank();
    }

    function test_removeLiquidity() public {
        address LiquidityProvider = 0xD79a0889091D0c2a29A4Dc2f395a0108c69820Cf;
        test_createLiquidityPool();
        vm.startPrank(LiquidityProvider);

        // console.log("MockEth balance", vrfDex.getEthBalance());
        // console.log("MockUsdt balance", vrfDex.getUsdtBalance());
        uint256 k_constantPro = vrfDex.constantProduct();

        assertEq(k_constantPro, 2000000000);
        console.log(vrfDex.getTotalLP());
        // assertEq(vrfDex.getTotalLP(), 100);

        vrfDex.removeLiquidity(1);
        uint256 k_constantProduct = vrfDex.constantProduct();

        assertEq(k_constantProduct, 1960200000);
        console.log(vrfDex.getTotalLP());

        uint256 LPTokens = vrfDex.liquidityProviderShare(LiquidityProvider);
        console.log("LP tokens of the liquidity provider is", LPTokens);
        vm.stopPrank();
    }

    function test_submitOrder() public {
        // address liquidityProvider = 0xD79a0889091D0c2a29A4Dc2f395a0108c69820Cf;
        address trader = 0x04c1A796D9049ce70c2B4A188Ae441c4c619983c;
        test_createLiquidityPool();
        // advance past the netBlockExecution so submitOrder will trigger fetchRandomNumber()
        vm.roll(vrfDex.netBlockExecution() + 1);

        vm.startPrank(trader);
        console.log("Current cycle:", vrfDex.getCycle());

        // submit an order which should call into the Supra router (mock) to request RNG
        vrfDex.submitOrder(1, 1, 1900);

        // the mock router increments its nonce when generateRequest is called
        uint256 routerNonce = mockSupraRouter.getCurrentNonce();
        assertEq(routerNonce, 1);

        // now simulate Supra returning randomness by calling the mock router's fulfill
        uint256 testRng = 7777;
        mockSupraRouter.fulfillRandomness(testRng);

        // after callback, the Dex should have stored the RNG and marked randomness ready
        assertEq(vrfDex.getRng(), testRng);
        assertEq(vrfDex.randomnessReady(), true);

        vm.stopPrank();
    }

    function test_submitOrder_fullFlow() public {
        // two traders
        address traderA = 0xD79a0889091D0c2a29A4Dc2f395a0108c69820Cf;
        address traderB = 0x04c1A796D9049ce70c2B4A188Ae441c4c619983c;

        // create initial liquidity pool
        test_createLiquidityPool();

    // mint tokens to traders and approve the Dex to pull them
    vm.startPrank(traderA);
    mockEthTokenContract.mint(traderA, 1000);
    mockEthTokenContract.provideApprove(traderA, address(vrfDex), 1000);
    vm.stopPrank();

    vm.startPrank(traderB);
    mockUsdtTokenContract.mint(traderB, 2000000);
    mockUsdtTokenContract.provideApprove(traderB, address(vrfDex), 2000000);
    vm.stopPrank();

    // advance past the netBlockExecution so the first submit triggers fetchRandomNumber()
    vm.roll(vrfDex.netBlockExecution() + 1);

    // first submit will call fetchRandomNumber() internally
    vm.startPrank(traderA);
    vrfDex.submitOrder(1, 50, 0); // eth -> usdt (this triggers generateRequest)
    vm.stopPrank();

    // the mock router should have recorded a nonce
    uint256 routerNonce = mockSupraRouter.getCurrentNonce();
    assertEq(routerNonce, 1);

    // simulate Supra returning randomness to Dex via the mock router
    uint256 testRng = 424242;
    mockSupraRouter.fulfillRandomness(testRng);


    // (we will check the router nonce after the second submit below)

    // snapshot pool balances BEFORE submitting the second order so we can compare
    // pre-closeBatch vs post-closeBatch (the second submit will trigger closeBatch)
    uint256 poolEthBefore = vrfDex.getEthBalance();
    uint256 poolUsdtBefore = vrfDex.getUsdtBalance();

    // now submit the second order (this will call closeBatch internally and execute the first batch)
    vm.startPrank(traderB);
    vrfDex.submitOrder(2, 100000, 0); // usdt -> eth
    vm.stopPrank();

    // the router should have been called twice (one for the first submit, one in the second submit)
    uint256 routerNonceAfter = mockSupraRouter.getCurrentNonce();
    assertEq(routerNonceAfter, 2, "expected router to have been invoked twice");

    // after the second submit, swaps should have executed for the first batch
    uint256 usdtReceivedA = mockUsdtTokenContract.balanceOf(traderA);
    assertTrue(usdtReceivedA > 0, "traderA should receive some USDT");

    // pool balances should have been updated by the internal closeBatch
    uint256 poolEthAfter = vrfDex.getEthBalance();
    uint256 poolUsdtAfter = vrfDex.getUsdtBalance();

    assertTrue(poolEthAfter != poolEthBefore || poolUsdtAfter != poolUsdtBefore, "pool balances should change after swaps");
    }
}

param(
    [string]$RpcUrl = $env:RPC_URL,
    [string]$TxHash = "0x9edea0b66aece76f0bc7e185f9ce5cac81ce41bdd1ec4d3cf1907274bc8aa730"
)

if (-not $RpcUrl) {
    throw "RPC_URL is required. Pass -RpcUrl or set the RPC_URL environment variable."
}

$body = @{
    jsonrpc = "2.0"
    id      = 1
    method  = "eth_getTransactionReceipt"
    params  = @($TxHash)
} | ConvertTo-Json -Depth 5

Invoke-RestMethod -Uri $RpcUrl -Method Post -Body $body -ContentType "application/json" |
    ConvertTo-Json -Depth 30

exports.handler = async () => ({
    statusCode: 501,
    body: JSON.stringify({ message: "not deployed yet" }),
});
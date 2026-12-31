import XCTest
import MacroXmlRpc
import MacroTestUtilities
import XmlRpc

final class IntrospectionTests: XCTestCase {

  private func send(_ call: XmlRpc.Call, to route: Route) throws
       -> XmlRpc.Response
  {
    let req = IncomingMessage(method: .POST, url: "/")
    let res = TestServerResponse()
    req.xmlRpcBody = .call(call)
    try route.handle(request: req, response: res) { (_: Any...) in
      XCTFail("Unhandled call: \(call.methodName)")
    }
    let xml = try res.writtenContent.toString()
    return try XCTUnwrap(XmlRpc.parseResponse(xml), xml)
  }

  func testSignaturesPutTheResultFirst() throws {
    let route = Route(id: "rpc")
      .rpc("size") { (values: [String]) -> Int in
        XCTFail("Introspection must not execute the handler")
        return values.count
      }
      .rpc("pick") { (flag: Bool, value: Double) in flag ? [ "x": value ] : [:] }
      .use(xmlrpc.introspection())

    XCTAssertEqual(try send(.init("system.methodSignature", "size"), to: route),
                   XmlRpc.Response([[ "int", "array" ]]))
    XCTAssertEqual(try send(.init("system.methodSignature", "pick"), to: route),
                   XmlRpc.Response([[ "struct", "boolean", "double" ]]))
  }

  func testOverloadsAreScopedToOneRequest() throws {
    let route = Route(id: "rpc")
      .rpc("sum") { (a: Int) in a }
      .rpc("sum") { (a: Int, b: Int) in a + b }
      .use(xmlrpc.introspection())

    for _ in 0..<2 {
      XCTAssertEqual(try send(.init("system.methodSignature", "sum"), to: route),
                     XmlRpc.Response([[ "int", "int" ], [ "int", "int", "int" ]]))
    }
    let help = try send(.init("system.methodHelp", "sum"), to: route)
    guard case .value(.string(let text)) = help else {
      return XCTFail("Expected help, got \(help)")
    }
    XCTAssertTrue(text.contains("sum(int) -> int\n"))
    XCTAssertTrue(text.contains("sum(int, int) -> int"))
  }

  func testIntrospectionMethodsUseTheSameSignatureFormat() throws {
    let route = Route(id: "rpc").use(xmlrpc.introspection())
    let expected = [
      "system.listMethods"     : [ "array" ],
      "getCapabilities"        : [ "struct" ],
      "system.methodSignature" : [ "array", "string" ],
      "system.methodHelp"      : [ "string", "string" ],
      "system.methodExist"     : [ "boolean", "string" ]
    ]
    for (name, signature) in expected {
      XCTAssertEqual(try send(.init("system.methodSignature", name), to: route),
                     XmlRpc.Response([signature]))
    }
  }

  func testSignatureWithTheFallbackBodyParser() throws {
    let route = Route(id: "rpc")
      .rpc("echo") { (s: String) in s }
      .use(xmlrpc.introspection())
    let req = IncomingMessage(method: .POST, url: "/",
                              headers: [ "Content-Type": "text/xml" ])
    req.body = .text(XmlRpc.Call("system.methodSignature", "echo").xmlString)
    let res = TestServerResponse()
    try route.handle(request: req, response: res) { (_: Any...) in
      XCTFail("Expected an introspection response")
    }
    XCTAssertEqual(XmlRpc.parseResponse(try res.writtenContent.toString()),
                   XmlRpc.Response([[ "string", "string" ]]))
  }

  func testNormalCallsAndFaultsStillUseTheTypedHandler() throws {
    let route = Route(id: "rpc")
      .rpc("add") { (a: Int, b: Int) in a + b }
      .use(xmlrpc.introspection())

    XCTAssertEqual(try send(.init("add", 20, 22), to: route), XmlRpc.Response(42))
    XCTAssertEqual(try send(.init("add", 1), to: route),
                   .fault(.init(code: 400, reason: "Invalid parameters")))
    XCTAssertEqual(try send(.init("system.methodSignature", "other"), to: route),
                   .fault(.init(code: 404, reason: "Unknown method 'other'.")))
  }
}

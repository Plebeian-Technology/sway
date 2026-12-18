// @lat: [[application-entrypoint-bootstrap-notes#Why both entrypoints provide Object.hasOwn]]
if (typeof Object.hasOwn !== "function") {
    Object.defineProperty(Object, "hasOwn", {
        configurable: true,
        writable: true,
        value: function hasOwn(object: object, key: PropertyKey): boolean {
            if (object === null || object === undefined) {
                throw new TypeError("Cannot convert undefined or null to object");
            }

            return Object.prototype.hasOwnProperty.call(object, key);
        },
    });
}

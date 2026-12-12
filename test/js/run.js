"use strict";

const scenarios = require("./scenarios");

const name = process.argv[2];
if (name === "--list") {
  console.log(Object.keys(scenarios).join("\n"));
} else {
  scenarios[name]().then(
    () => console.log(`ok ${name}`),
    (e) => {
      console.error(e && e.stack ? e.stack : e);
      process.exit(1);
    }
  );
}

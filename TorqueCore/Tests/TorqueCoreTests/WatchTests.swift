import XCTest
@testable import TorqueCore

final class WatchTests: XCTestCase {
    func testAmounts() {
        for (s, c) in [("1.299,00", 129900), ("1,299.00", 129900), ("1299", 129900), ("1299.00", 129900), ("49,-", 4900), ("49,–", 4900), ("1.299", 129900), ("12.345.678", 1234567800), ("0.999", 99), ("9,9", 990),
                       ("19.99", 1999), ("1 299,50", 129950), ("1'299.50", 129950), ("0,99", 99)] { XCTAssertEqual(PriceFinder.cents(s), c, s) }
        for s in ["", "abc", "-5", "1.2.3,", "12345678901234567"] { XCTAssertNil(PriceFinder.cents(s), s) }
        XCTAssertEqual(PagePrice(cents: 129900, sure: true).text, "1.299,00 €"); XCTAssertEqual(PagePrice(cents: 99, sure: true).text, "0,99 €"); XCTAssertEqual(PagePrice(cents: 123456789, currency: "CHF", sure: true).text, "1.234.567,89 CHF")
    }
    func price(_ html: String, _ text: String = "") -> PagePrice? { PriceFinder.find(html: html, text: text) }
    func testProductData() {
        let ld = { (s: String) in "<script type=\"application/ld+json\">\(s)</script>" }
        XCTAssertEqual(price(ld(#"{"@type":"Product","name":"Rad","offers":{"@type":"Offer","price":"1299.00","priceCurrency":"EUR"}}"#)), PagePrice(cents: 129900, sure: true))
        XCTAssertEqual(price(ld(#"{"@graph":[{"@type":"WebSite"},{"@type":["Product"],"offers":[{"price":49.9,"priceCurrency":"EUR"}]}]}"#))?.cents, 4990)
        XCTAssertEqual(price(ld(#"{"@type":"Product","offers":{"@type":"AggregateOffer","lowPrice":"19,99","priceCurrency":"CHF"}}"#)), PagePrice(cents: 1999, currency: "CHF", sure: true))
        XCTAssertEqual(price(ld(#"{"@type":"ProductGroup","hasVariant":[{"@type":"Product","offers":{"priceSpecification":{"price":"5.50","priceCurrency":"EUR"}}}]}"#))?.cents, 550)
        XCTAssertEqual(price(ld("kaputt") + ld(#"[{"@type":"Product","offers":{"price":"7"}}]"#))?.cents, 700)
        // Das Produkt geht vor einem Angebot ohne Produkt
        XCTAssertEqual(price(ld(#"{"@type":"Offer","price":"1"}"#) + ld(#"{"@type":"Product","offers":{"price":"2"}}"#))?.cents, 200)
    }
    func testMeta() {
        XCTAssertEqual(price(#"<meta property="product:price:amount" content="89.95"><meta property="product:price:currency" content="EUR">"#), PagePrice(cents: 8995, sure: true))
        XCTAssertEqual(price(#"<meta content="89,95 €" property='og:price:amount'/>"#)?.cents, 8995); XCTAssertEqual(price(#"<span itemprop="price" content="12.00">12 €</span>"#)?.cents, 1200)
        XCTAssertNil(price(#"<meta name="price-range" content="99">"#))
    }
    func testVisibleText() {
        XCTAssertEqual(price("", "Fahrrad\nstatt 1.499,00 €\n1.299,00 €\nzzgl. 4,90 € Versand"), PagePrice(cents: 129900, sure: false))
        XCTAssertEqual(price("", "UVP 99,99 € nur 79,99 €")?.cents, 7999); XCTAssertEqual(price("", "Preis: EUR 49,90")?.cents, 4990); XCTAssertEqual(price("", "Nur 49,- €")?.cents, 4900)
        XCTAssertEqual(price("", "Rate 19,90 € im Monat\nKaufpreis 499 €")?.cents, 49900); XCTAssertNil(price("", "Tel. 0821 12345, 100 % Baumwolle"))
    }

    // MARK: Text und Vergleich

    func testLines() {
        XCTAssertEqual(PageText.lines("- Hallo  Welt\nHallo Welt\nvor 5 Minuten\nStand: 12.12.2026\n14:30 Uhr\nok\nWir nutzen Cookies\n12 Aufrufe\nVor 5 Minuten eingeparkt und weg"), ["Hallo Welt", "Vor 5 Minuten eingeparkt und weg"])
        let c = PageText.change(from: ["aaaa", "bbbb", "cccc"], to: ["aaaa", "bbbb", "dddd"]); XCTAssertEqual(c.percent, 50); XCTAssertEqual(c.added, ["dddd"]); XCTAssertEqual(c.removed, ["cccc"])
        XCTAssertTrue(PageText.contains("nicht  verfügbar", in: "Derzeit NICHT\nverfügbar")); XCTAssertFalse(PageText.contains(" ", in: "x"))
    }
    func sight(_ c: Int) -> WatchSight { WatchSight(price: PagePrice(cents: c, sure: true)) }
    func testPriceNews() {
        let any = WatchKind.price(below: nil), goal = WatchKind.price(below: 9000)
        XCTAssertNil(WatchLogic.news(any, old: nil, new: sight(10000), percent: 1), "der erste Blick meldet nichts"); XCTAssertNil(WatchLogic.news(any, old: sight(10000), new: sight(9950), percent: 1))
        XCTAssertEqual(WatchLogic.news(any, old: sight(10000), new: sight(9500), percent: 1), "Gefallen auf 95,00 €, vorher 100,00 €."); XCTAssertNotNil(WatchLogic.news(any, old: sight(10000), new: sight(10500), percent: 5))
        XCTAssertNil(WatchLogic.news(any, old: sight(10000), new: WatchSight(), percent: 1), "kein Preis gefunden ist keine Änderung")
        XCTAssertNil(WatchLogic.news(goal, old: sight(10000), new: sight(9500), percent: 0)); XCTAssertNotNil(WatchLogic.news(goal, old: sight(10000), new: sight(9000), percent: 0))
        XCTAssertNotNil(WatchLogic.news(goal, old: nil, new: sight(8000), percent: 0)); XCTAssertNil(WatchLogic.news(goal, old: sight(8900), new: sight(8900), percent: 0)); XCTAssertNotNil(WatchLogic.news(goal, old: sight(8900), new: sight(8000), percent: 0))
    }
    func testOtherNews() {
        XCTAssertEqual(WatchLogic.news(.phrase("ausverkauft"), old: WatchSight(found: true), new: WatchSight(found: false), percent: 0), "„ausverkauft“ steht nicht mehr auf der Seite.")
        XCTAssertNil(WatchLogic.news(.phrase("x"), old: nil, new: WatchSight(found: true), percent: 0))
        let a = WatchSight(lines: (0..<20).map { "Zeile \($0)" }), b = WatchSight(lines: (0..<20).map { "Zeile \($0)" } + ["Tickets ab Montag"])
        XCTAssertEqual(WatchLogic.news(.page, old: a, new: b, percent: 1), "Neu: „Tickets ab Montag“"); XCTAssertNil(WatchLogic.news(.page, old: a, new: b, percent: 10)); XCTAssertNil(WatchLogic.news(.page, old: a, new: a, percent: 0))
    }
    func testPoliteness() {
        XCTAssertEqual(WatchLogic.wait(.fine, everyHours: 0, fails: 0).seconds, 3600, "nie öfter als stündlich"); XCTAssertEqual(WatchLogic.wait(.fine, everyHours: 6, fails: 0).seconds, 21600)
        XCTAssertEqual(WatchLogic.wait(.refused, everyHours: 1, fails: 1).seconds, 86400); XCTAssertEqual(WatchLogic.wait(.refused, everyHours: 1, fails: 2).seconds, 172800); XCTAssertTrue(WatchLogic.wait(.refused, everyHours: 1, fails: 3).stop)
        XCTAssertEqual(WatchLogic.wait(.limited(retryAfter: nil), everyHours: 1, fails: 1).seconds, 21600); XCTAssertEqual(WatchLogic.wait(.limited(retryAfter: 90000), everyHours: 1, fails: 1).seconds, 90000)
        XCTAssertEqual(WatchLogic.wait(.limited(retryAfter: .max), everyHours: 1, fails: 99).seconds, 7 * 86400); XCTAssertFalse(WatchLogic.wait(.server, everyHours: 1, fails: 50).stop); XCTAssertTrue(WatchLogic.wait(.robots, everyHours: 1, fails: 1).stop)
        for o in [WatchLogic.Outcome.fine, .network, .gone, .refused, .limited(retryAfter: 1), .server, .unreadable] { XCTAssertGreaterThanOrEqual(WatchLogic.wait(o, everyHours: 1, fails: 1).seconds, 3600) }
    }
    func testRobots() {
        let r = RobotRules("User-agent: *\nDisallow: /suche\nDisallow: /*.pdf$\nAllow: /suche/hilfe\n\nUser-agent: Boese\nUser-agent: Schlimm\nDisallow: /", agent: "Timely")
        XCTAssertTrue(r.allows("/")); XCTAssertTrue(r.allows("")); XCTAssertFalse(r.allows("/suche?q=a")); XCTAssertTrue(r.allows("/suche/hilfe/a")); XCTAssertFalse(r.allows("/a/b.pdf")); XCTAssertTrue(r.allows("/a/b.pdf?x"))
        XCTAssertFalse(RobotRules("User-agent: Boese\nUser-agent: Timely\nDisallow: /", agent: "Timely").allows("/a")); XCTAssertTrue(RobotRules("User-agent: *\nDisallow: /\nUser-agent: timely\nDisallow:", agent: "Timely").allows("/a"))
        XCTAssertFalse(RobotRules("User-agent: *\r\nDisallow: /typo3/ # intern\r\n", agent: "Timely").allows("/typo3/x")); XCTAssertTrue(RobotRules("", agent: "Timely").allows("/a")); XCTAssertTrue(RobotRules("<html>404</html>", agent: "Timely").allows("/a"))
        XCTAssertFalse(RobotRules("User-agent: *\nDisallow: /a*b*c", agent: "T").allows("/axxbxxc")); XCTAssertTrue(RobotRules("User-agent: *\nDisallow: /a*b*c", agent: "T").allows("/axxcxxb"))
    }
}

final class RadioTests: XCTestCase {
    var cal: Calendar { var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(identifier: "Europe/Berlin")!; return c }
    var now: Date { cal.date(from: DateComponents(year: 2026, month: 12, day: 23, hour: 7))! }
    let feed = """
    <?xml version="1.0" encoding="UTF-8"?><rss version="2.0" xmlns:content="http://purl.org/rss/1.0/modules/content/"><channel><title>Beispiel</title><link>https://example.org</link>
    <item><title>Brücke &amp; Tunnel gesperrt</title><link>https://example.org/1</link><description><![CDATA[<p>Die Brücke bleibt bis Montag für alle Fahrzeuge gesperrt. Danach fährt wieder [&#8230;]</p> <p>Der Beitrag <a href="x">Brücke</a> erschien zuerst auf <a href="y">Beispiel</a>.</p>]]></description><pubDate>Wed, 23 Dec 2026 05:00:00 +0100</pubDate><category><![CDATA[Landkreis Augsburg]]></category><content:encoded><![CDATA[GEHEIMER VOLLTEXT]]></content:encoded></item>
    <item><title>Alte Meldung</title><link>https://example.org/2</link><description>x</description><pubDate>Wed, 16 Dec 2026 05:00:00 +0100</pubDate></item>
    <item><title>Neuer Radweg</title><link>https://example.org/3</link><description>Kurz.</description><pubDate>2026-12-23T05:30:00Z</pubDate><category>Hof</category></item>
    </channel></rss>
    """
    func testFeed() {
        let all = NewsFeed.items(Data(feed.utf8), source: "Beispiel"); XCTAssertEqual(all.count, 3)
        XCTAssertEqual(all[0].title, "Brücke & Tunnel gesperrt"); XCTAssertEqual(all[0].summary, "Die Brücke bleibt bis Montag für alle Fahrzeuge gesperrt. Danach fährt wieder"); XCTAssertFalse("\(all)".contains("VOLLTEXT"))
        XCTAssertEqual(NewsFeed.fresh(all, now: now).map(\.title), ["Neuer Radweg", "Brücke & Tunnel gesperrt"]); XCTAssertEqual(NewsFeed.fresh(all, now: now, about: ["Augsburg"]).map(\.title), ["Brücke & Tunnel gesperrt"])
        XCTAssertEqual(NewsFeed.items(Data("<html>".utf8), source: "x"), []); XCTAssertEqual(NewsFeed.items(Data(), source: "x"), [])
    }
    func input(_ minutes: Int) -> RadioInput {
        var i = RadioInput(date: now); i.minutes = minutes; i.bite = 8; i.name = "Alex"
        i.weather = .init(place: "Augsburg", now: -2, low: -4, high: 3, text: "Bewölkt", rain: 70, soon: nil)
        i.events = (1...6).map { .init(title: "Termin \($0)", clock: "\($0 + 8):00") }; i.tasks = ["Müll", "Miete"]; i.mails = [("Kim", "Re: Umzug"), ("Post", "Paket")]; i.waiting = ["Kim"]
        i.news = (1...12).map { NewsItem(title: "Meldung \($0)", summary: "Das ist ein erklärender Satz mit genug Wörtern für die Sendung \($0) hier. Mehr nicht.", link: "https://example.org/\($0)", date: now, topics: [], source: "Die Tagesschau") }
        i.region = (1...8).map { NewsItem(title: "Region \($0)", summary: "Auch hier steht ein erklärender Satz mit genug Wörtern für die Sendung \($0) bereit. Ende.", link: "https://example.org/r\($0)", date: now, topics: [], source: "Presse Augsburg") }
        return i
    }
    func testLengths() {
        for m in [1, 3, 5] { let w = RadioScript.words(RadioScript.build(input(m), calendar: cal)); XCTAssertLessThan(Double(w), Double(m) * 150, "\(m)"); XCTAssertGreaterThan(w, m * 60, "\(m)") }
    }
    func testScript() {
        let p = RadioScript.build(input(3), calendar: cal); XCTAssertEqual(p.map(\.kind), [.opening, .weather, .agenda, .mail, .news, .region, .closing])
        XCTAssertTrue(p[0].text.contains("Mittwoch, der 23. Dezember")); XCTAssertTrue(p[1].text.contains("minus 2 Grad")); XCTAssertTrue(p[3].text.contains("Kim: Umzug.")); XCTAssertTrue(p[4].text.contains("Die Tagesschau meldet:")); XCTAssertFalse(p[4].sources.isEmpty)
    }
    func testBare() {
        var i = RadioInput(date: now); XCTAssertEqual(RadioScript.build(i, calendar: cal).map(\.kind), [.opening, .closing])
        i.newsFailed = true; i.events = []; XCTAssertEqual(RadioScript.build(i, calendar: cal).map(\.kind), [.opening, .agenda, .news, .closing])
    }
    func testFirstSentence() {
        XCTAssertEqual(RadioScript.firstSentence("Am 24. Dezember schließt das Amt schon mittags. Danach nicht."), "Am 24. Dezember schließt das Amt schon mittags.")
        XCTAssertNil(RadioScript.firstSentence("Kurz.")); XCTAssertNil(RadioScript.firstSentence(String(repeating: "lang ", count: 80)))
    }
    func testMerge() {
        let parts = [RadioPart(.weather, "Gerade 5 Grad in Augsburg."), RadioPart(.agenda, "Ein Termin heute. 9:00 Uhr: Zahnarzt."), RadioPart(.news, "Die Nachrichten. A.")]
        let m = RadioScript.merge("Vorrede\n## weather\nFünf Grad, also 5, zieh dich an.\n## agenda\nHeute geht es zum Zahnarzt.\n## news\nErfundene Meldung von heute.", into: parts)
        XCTAssertEqual(m[0].text, "Fünf Grad, also 5, zieh dich an."); XCTAssertEqual(m[1], parts[1], "Uhrzeit fehlt"); XCTAssertEqual(m[2], parts[2], "Nachrichten bleiben")
        XCTAssertEqual(RadioScript.merge("## weather\nHeute 12 Grad und Sonne pur.", into: parts)[0], parts[0], "erfundene Zahl"); XCTAssertEqual(RadioScript.merge("", into: parts), parts)
    }
    func testNeeds() {
        XCTAssertFalse(OrderNeeds.of("Ein englisches Wort erklären").personal); XCTAssertTrue(OrderNeeds.of("Ein englisches Wort erklären").isEmpty); XCTAssertFalse(OrderNeeds.of("Schlagzeilen und das Wetter").personal)
        XCTAssertTrue(OrderNeeds.of("Meine Woche zusammenfassen").isSuperset(of: [.calendar, .journal, .own])); XCTAssertTrue(OrderNeeds.of("Neue Mails zusammenfassen").contains(.mail))
        XCTAssertTrue(OrderNeeds.isReminder("Erinnere mich ans Zähneputzen")); XCTAssertTrue(OrderNeeds.isReminder("An die Tabletten erinnern")); XCTAssertFalse(OrderNeeds.isReminder("Woche zusammenfassen"))
        XCTAssertEqual(OrderNeeds.reminderText("Erinnere mich ans Zähneputzen"), "Zähneputzen"); XCTAssertEqual(OrderNeeds.reminderText("An die Tabletten erinnern"), "Tabletten")
        XCTAssertLessThan(OrderNeeds.title(String(repeating: "sehr langer Auftrag ", count: 9)).count, 45)
    }
}

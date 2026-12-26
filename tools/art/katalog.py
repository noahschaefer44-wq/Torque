"""Zeichnet den Bilderkatalog. Ausgabe: TorqueCore/Sources/TorqueCore/PictureData.swift und ein Bogen zum Ansehen."""
import math,random,sys
F=dict(A='FFC777',O='F2A23F',C='FFF3DE',W='FFFFFF',K='1B1206',B='5B8DEF',R='E2503F',G='8CC152',N='B98A52',D='8A5A30',S='D9D6CE',M='D98AC0',L='CFE0FF',Y='FFE38A',Z='5C5C62',T='4FB3A5',P='F0C6B4')
P={}
class Q:
    def __init__(s): s.o=[]
    def f(s,v): return ('%.1f'%v).rstrip('0').rstrip('.')
    def pts(s,p): return ' '.join(s.f(x)+','+s.f(y) for x,y in p)
    def b(s,c,*p,w=3): s.o.append(f'b{c}{s.f(w)} {s.pts(p)}');return s
    def i(s,*p,w=2.6,c='K'): s.o.append(f'i{c}{s.f(w)} {s.pts(p)}');return s
    def a(s,c,*p): s.o.append(f'a{c}0 {s.pts(p)}');return s
    def c(s,c,x,y,r,ry=None,w=3): s.o.append(f'd{c}{s.f(w)} {s.f(x)},{s.f(y)} {s.f(r)},{s.f(ry or r)}');return s
    def r(s,c,x,y,W,H,w=3,k=3):
        k=min(k,W/3,H/3);return s.b(c,(x+k,y),(x+W/2,y-.6),(x+W-k,y),(x+W,y+k),(x+W+.4,y+H/2),(x+W,y+H-k),(x+W-k,y+H),(x+W/2,y+H+.5),(x+k,y+H),(x,y+H-k),(x-.4,y+H/2),(x,y+k),w=w)
def pic(n,keys,q): P[n]=(keys,';'.join(q.o))
q=Q
# Sport
pic('hantel','gym torso limbs krafttraining workout fitness hanteln pumpen beintag push pull training sport trainieren latzug bankdrücken rücken bizeps trizeps schultern schulter brust beine bauch oberkörper unterkörper ganzkörper',q().i((34,52),(66,48),w=8).i((34,52),(66,48),w=4,c='S').r('A',18,30,14,44).r('O',9,40,10,26).r('A',68,26,14,44).r('O',81,36,10,26))
pic('laufen','laufen joggen lauf rennen sprint marathon ausdauer sporttest',q().b('B',(10,58),(28,40),(38,52),(58,58),(86,64),(90,74),(50,78),(12,76)).b('W',(8,76),(50,78),(91,74),(90,84),(50,87),(10,85)).i((42,54),(38,62)).i((50,57),(46,65)).i((58,59),(54,67)))
pic('schwimmen','schwimmen schwimmbad freibad hallenbad baden see',q().i((24,42),(38,26),(56,34),(66,48),w=7).c('P',76,40,9).i((8,60),(22,54),(36,62),(50,55),(64,62),(78,55),(92,61),w=5,c='B').i((8,76),(22,70),(36,78),(50,71),(64,78),(78,71),(92,77),w=5,c='B'))
pic('rad','rad fahrrad radfahren radtour bike mountainbike',q().c('W',25,66,17).c('W',75,66,17).i((25,66),(40,40),(64,40),(48,66),(25,66)).i((48,66),(38,34)).i((75,66),(62,32),(70,28)).i((32,34),(44,33),w=5))
pic('fussball','fußball fussball bolzen spiel match stadion fca bundesliga kicken',q().c('W',50,50,36).b('K',(50,38),(61,46),(57,59),(43,59),(39,46),w=1).i((50,38),(50,15)).i((61,46),(83,38)).i((57,59),(70,78)).i((43,59),(30,78)).i((39,46),(17,38)))
pic('klettern','klettern bouldern kletterhalle',q().b('N',(20,90),(28,54),(18,28),(40,12),(72,16),(82,46),(76,90)).c('R',38,34,7).c('B',62,44,8).c('G',42,62,8).c('Y',62,74,7))
pic('yoga','yoga dehnen stretching meditation meditieren entspannen',q().b('T',(10,72),(50,66),(90,72),(88,82),(50,86),(12,82)).c('P',50,24,10).b('M',(38,38),(50,34),(62,38),(62,60),(50,64),(38,60)).i((38,44),(22,58),(34,64),w=5).i((62,44),(78,58),(66,64),w=5).i((26,72),(50,64),(74,72),w=6))
pic('tennis','tennis badminton tischtennis padel squash',q().i((60,60),(84,88),w=7,c='D').c('W',42,40,28,30).i((24,26),(60,58),w=1.6).i((20,40),(50,66),w=1.6).i((34,14),(66,46),w=1.6).i((60,22),(24,56),w=1.6).i((66,34),(32,66),w=1.6).c('Y',80,26,9))
pic('wandern','wandern berg berge bergtour ausflug wanderung alpen',q().b('S',(6,82),(32,34),(46,52),(62,18),(94,82)).b('W',(52,38),(62,18),(72,38),(64,42),(58,36)).i((18,84),(82,84),w=3,c='G').c('Y',18,22,8))
pic('ski','ski skifahren snowboard piste schlittschuh eislaufen',q().i((22,88),(60,12),w=6,c='R').i((44,90),(82,14),w=6,c='B').i((14,72),(46,78)).i((58,34),(90,40)).c('Z',14,72,4).c('Z',90,40,4))
# Körperpflege, Gesundheit
pic('tube','skincare hautpflege creme gesicht tretinoin azelainsäure azelain sonnencreme moisturizer pflege serum eincremen kopfhaut',q().b('C',(28,8),(50,6),(72,8),(70,40),(62,76),(50,78),(38,76),(30,40)).i((29,16),(50,14),(71,16)).b('O',(40,78),(60,78),(61,92),(50,94),(39,92)).a('A',(34,36),(50,34),(66,36),(64,52),(50,53),(36,52),(34,36)).i((41,44),(58,43),w=2))
pic('zahnarzt','zahnarzt zahn zähne kieferorthopäde zahnreinigung prophylaxe',q().b('W',(24,22),(38,14),(50,20),(64,14),(78,24),(78,46),(70,62),(66,86),(58,86),(52,62),(44,64),(40,86),(32,84),(28,60),(22,44)).i((34,28),(32,40),w=3,c='B'))
pic('zahnbuerste','zähne putzen zähneputzen zahnpasta',q().i((14,84),(66,34),w=10,c='B').i((14,84),(66,34),w=2,c='W').r('W',60,14,26,14).i((66,14),(66,28),w=2).i((73,14),(73,28),w=2).i((80,14),(80,28),w=2).b('L',(58,12),(70,4),(88,8),(90,16),(76,14)))
pic('arzt','arzt arzttermin doktor hausarzt hautarzt untersuchung blutabnahme praxis vorsorge orthopäde augenarzt',q().i((24,14),(24,40),(38,52),(52,40),(52,14),w=4.500,c='Z').i((38,52),(40,74),(58,82),(72,70),(72,56),w=4.500,c='Z').c('S',72,48,11).c('W',72,48,5,w=2).c('Z',24,13,4).c('Z',52,13,4))
pic('tablette','tabletten medikament medikamente pille supplements vitamine kreatin omega zink magnesium apotheke rezept',q().b('W',(16,58),(48,24),(62,18),(74,28),(70,42),(38,76),(24,82),(12,72)).a('R',(44,30),(50,24),(62,20),(72,28),(69,41),(56,53),(44,30)).i((32,42),(56,64),w=3).c('Y',76,74,11).i((69,74),(83,74),w=2))
pic('dusche','duschen dusche baden waschen haare shampoo',q().i((20,90),(20,18),(48,12),(56,26),w=5,c='Z').b('S',(38,30),(56,24),(76,30),(78,38),(38,38)).i((44,48),(42,58),w=3,c='B').i((56,48),(56,60),w=3,c='B').i((68,48),(70,58),w=3,c='B').i((48,68),(47,78),w=3,c='B').i((64,68),(65,80),w=3,c='B'))
pic('friseur','friseur haare schneiden haarschnitt barbier barber bart',q().i((26,14),(62,62),w=6,c='S').i((74,14),(38,62),w=6,c='S').i((26,14),(62,62),w=1.5).i((74,14),(38,62),w=1.5).c('R',30,74,12).c('R',70,74,12).c('W',30,74,5,w=2).c('W',70,74,5,w=2).c('K',50,46,2.5,w=0))
pic('bett','schlafen bett ins bett bettzeit schlaf hinlegen nickerchen',q().r('D',8,30,8,54).b('C',(16,56),(18,46),(36,46),(38,58)).b('B',(16,58),(40,50),(88,54),(92,72),(16,72)).i((14,72),(94,72),w=5,c='D').i((92,60),(92,84),w=5,c='D').i((60,20),(72,20),(60,34),(73,34),w=3).i((80,10),(88,10),(80,20),(89,20),w=2.5))
pic('wecker','wecker aufstehen aufwachen früh raus wecken',q().c('R',28,22,12).c('R',72,22,12).c('W',50,54,32).i((50,54),(50,34),w=4).i((50,54),(64,60),w=4).i((26,80),(18,92),w=5).i((74,80),(82,92),w=5).c('K',50,54,3,w=0))
pic('mond','nacht abend gute nacht mond ruhe',q().b('Y',(58,8),(38,26),(34,50),(46,74),(70,84),(84,78),(66,92),(40,88),(18,68),(14,42),(28,18)).c('Y',76,34,4,w=2).c('Y',88,54,3,w=2))
pic('puls','puls blutdruck herz kardio ekg gesundheit',q().b('R',(50,86),(20,60),(10,38),(20,18),(40,18),(50,32),(60,18),(80,18),(90,38),(80,60)).i((18,48),(36,48),(43,34),(53,64),(60,48),(82,48),w=3.500,c='W'))
pic('waage','waage wiegen gewicht abmessen',q().r('L',12,24,76,60,k=10).b('W',(30,34),(50,30),(70,34),(68,50),(50,47),(32,50)).i((50,47),(56,36),w=3,c='R'))
# Haushalt
pic('besen','aufräumen zimmer putzen fegen kehren hausputz sauber machen ordnung',q().i((86,8),(66,30),(48,48),w=6,c='D').b('A',(42,42),(56,54),(48,78),(28,88),(10,74),(24,56)).i((46,58),(36,70),(30,82),w=2).i((39,53),(28,64),(20,76),w=2))
pic('staubsauger','staubsaugen saugen staubsauger',q().b('R',(40,62),(56,48),(80,50),(92,66),(88,82),(44,82)).i((52,54),(40,30),(24,12),(16,18),w=5,c='Z').i((16,18),(14,74),w=5,c='Z').r('Z',6,74,20,9).c('K',56,84,6).c('K',82,84,6))
pic('waesche','wäsche waschen waschmaschine wäsche aufhängen bügeln trockner',q().r('W',16,10,68,80,k=6).c('L',50,56,23).i((34,58),(44,52),(54,60),(66,54),w=4,c='B').c('R',28,20,3.5,w=2).i((44,20),(74,20),w=3,c='S'))
pic('muell','müll mülltonne müll rausbringen tonne papier altpapier gelbe tonne biomüll recycling pfand',q().r('G',24,30,52,58,k=5).r('G',18,18,64,12).i((40,42),(41,76)).i((60,42),(59,76)).i((42,18),(44,10),(56,10),(58,18)))
pic('kochen','kochen essen machen abendessen mittagessen vorkochen meal prep küche',q().i((10,50),(24,50),w=6,c='Z').i((76,50),(92,50),w=6,c='Z').b('S',(20,42),(50,40),(80,42),(76,78),(50,84),(24,78)).b('R',(18,36),(50,30),(82,36),(80,44),(50,42),(20,44)).c('Z',50,26,4).i((36,20),(32,10),w=2.5,c='Z').i((64,20),(68,9),w=2.5,c='Z'))
pic('einkauf','einkaufen einkauf supermarkt aldi lidl rewe edeka lebensmittel besorgen',q().b('N',(20,38),(50,35),(80,38),(84,90),(50,93),(16,90)).b('G',(30,38),(24,20),(36,10),(44,22),(42,37)).i((58,38),(70,8),w=7,c='A').c('R',52,30,9).i((34,58),(50,68),(66,58),w=3))
pic('spuelen','spülen abwasch geschirr spülmaschine abspülen',q().c('W',40,46,28).c('L',40,46,17,w=2).i((76,14),(76,86),w=4,c='S').i((70,14),(70,32),(82,32),(82,14),w=2.5).c('L',20,82,7,w=2).c('L',34,88,5,w=2).c('L',58,84,8,w=2))
pic('pflanze','blumen gießen pflanzen pflanze garten rasen mähen gärtnern',q().b('O',(30,60),(50,58),(70,60),(64,90),(50,92),(36,90)).i((50,58),(50,30),w=3.5,c='G').b('G',(50,42),(30,40),(16,24),(34,20),(48,32)).b('G',(50,34),(56,14),(78,8),(80,24),(64,36)))
pic('werkzeug','reparieren reparatur werkzeug handwerker bauen basteln montieren baumarkt',q().i((20,84),(62,40),w=10,c='S').b('S',(58,46),(50,30),(60,12),(66,24),(76,28),(88,20),(84,40),(70,48)).c('W',22,82,3.5,w=2))
pic('schluessel','schlüssel wohnung wohnungsübergabe übergabe umzug besichtigung einzug auszug',q().c('Y',28,34,20).c('W',24,30,7).i((42,48),(82,86),w=8,c='O').i((70,74),(60,84),w=6,c='O').i((80,84),(71,93),w=6,c='O'))
pic('haus','zuhause haus daheim miete vermieter eigentümer hausverwaltung immobilie objekt',q().r('C',22,44,56,44).b('R',(10,46),(50,10),(90,46),(50,44)).r('D',42,62,16,26).r('L',28,54,11,11).r('L',62,54,11,11))
pic('moebel','sofa möbel ikea couch chillen',q().b('T',(18,50),(20,28),(50,24),(80,28),(82,50)).b('T',(8,48),(20,46),(22,62),(78,62),(80,46),(92,48),(90,78),(10,78)).i((20,78),(18,88),w=4).i((80,78),(82,88),w=4).i((50,28),(50,60),w=2))
# Arbeit, Schule
pic('laptop','büro arbeit arbeiten homeoffice computer laptop meeting präsentation rechner job',q().r('Z',18,18,64,46,k=4).r('L',24,24,52,34,w=2).b('S',(6,72),(18,64),(82,64),(94,72),(90,80),(10,80)).i((32,34),(52,34),w=3,c='B').i((32,43),(64,43),w=3,c='B'))
pic('schule','schule berufsschule unterricht klasse uni vorlesung seminar kurs',q().b('B',(26,30),(50,22),(74,30),(80,86),(50,90),(20,86)).i((38,26),(40,12),(60,12),(62,26),w=4).b('A',(30,58),(50,55),(70,58),(70,82),(50,84),(30,82)).i((42,68),(58,68),w=4).i((28,44),(72,44),w=2))
pic('lernen','lernen lesen buch prüfung klausur hausaufgaben bücher test vorbereiten',q().b('W',(50,26),(28,16),(8,22),(8,76),(28,70),(50,80)).b('W',(50,26),(72,16),(92,22),(92,76),(72,70),(50,80)).i((18,34),(40,37),w=2).i((18,46),(40,49),w=2).i((18,58),(34,60),w=2).i((60,37),(82,34),w=2).i((60,49),(82,46),w=2).i((60,61),(74,58),w=2))
pic('stift','schreiben berichtsheft notieren bewerbung ausfüllen formular unterschreiben bericht',q().b('W',(14,8),(66,8),(68,90),(14,92)).i((24,26),(56,25),w=2.4,c='B').i((24,38),(56,38),w=2.4,c='B').i((24,50),(44,50),w=2.4,c='B').i((50,72),(84,30),w=9).i((51,71),(84,30),w=5,c='A').i((48,75),(51,71),w=4))
pic('kalender','termin verabredung frist deadline stichtag abgabe datum',q().r('W',12,18,76,72,k=6).b('R',(12,24),(20,18),(80,18),(88,24),(88,38),(12,38)).i((30,10),(30,26),w=5).i((70,10),(70,26),w=5).i((40,54),(60,74),w=4,c='R').i((60,54),(40,74),w=4,c='R'))
pic('telefon','anrufen telefonieren telefonat anruf telefon rückruf hotline',q().b('G',(18,16),(34,10),(42,28),(34,38),(46,56),(62,66),(72,58),(90,68),(84,84),(64,90),(38,78),(18,52),(10,30)).i((58,20),(74,26),(80,42),w=3.5,c='B').i((58,34),(66,38),w=3.5,c='B'))
pic('handy','handy smartphone app bildschirm display vertrag tarif',q().r('Z',28,6,44,88,k=8).r('L',33,16,34,64,w=2).c('W',50,87,3,w=1.5).c('R',42,28,5,w=2).c('G',57,28,5,w=2).c('Y',42,42,5,w=2).c('B',57,42,5,w=2))
pic('brief','post brief briefkasten einschreiben mail schreiben antworten',q().r('W',8,24,84,56,k=4).i((10,26),(50,56),(90,26),w=3).i((10,78),(38,50),w=2).i((90,78),(62,50),w=2).c('R',50,54,7,w=2.5))
pic('paket','paket abholen dhl hermes retoure zurückschicken lieferung päckchen amazon',q().b('N',(8,34),(50,22),(92,34),(90,82),(50,92),(10,82)).i((8,34),(50,46),(92,34)).i((50,46),(50,92)).b('Y',(28,28),(38,25),(78,37),(78,50),(68,52),(68,41),w=2))
pic('geld','geld bank überweisen überweisung rechnung bezahlen zahlen miete sparen gehalt steuer steuererklärung konto',q().r('G',8,28,72,42,k=4).c('W',44,49,12).i((49,44),(42,44),(39,49),(42,54),(49,54),w=2.5).i((37,49),(47,49),w=2).c('Y',78,72,14).c('Y',78,72,8,w=2))
pic('amt','amt behörde rathaus bürgeramt ausweis personalausweis reisepass führerschein zulassung',q().b('S',(8,34),(50,10),(92,34)).i((20,40),(20,72),w=8,c='C').i((40,40),(40,72),w=8,c='C').i((60,40),(60,72),w=8,c='C').i((80,40),(80,72),w=8,c='C').i((10,37),(90,37),w=5).i((8,78),(92,78),w=5).i((4,88),(96,88),w=5))
pic('gespraech','gespräch besprechung treffen reden teamrunde sitzung vorstellungsgespräch interview konferenz',q().b('B',(8,18),(34,10),(60,18),(62,42),(40,50),(26,64),(24,50),(8,42)).b('W',(44,54),(70,48),(92,56),(92,76),(80,82),(80,94),(68,84),(46,78)).c('W',24,31,3,w=0).c('W',35,31,3,w=0).c('W',46,31,3,w=0))
pic('koffer','reise urlaub verreisen koffer packen koffer ferien trip',q().r('O',10,32,80,54,k=8).i((36,32),(36,16),(64,16),(64,32),w=5).i((26,32),(26,86),w=4,c='D').i((74,32),(74,86),w=4,c='D').c('B',50,58,9,w=2.5))
pic('tasche','sporttasche packen tasche rucksack packliste mitnehmen',q().b('B',(8,46),(30,38),(70,38),(92,46),(90,82),(50,86),(10,82)).i((30,40),(34,18),(66,18),(70,40),w=5,c='Z').i((10,56),(90,56),w=3).i((44,56),(44,64),w=4,c='Y'))
# Unterwegs
pic('auto','auto fahren werkstatt tüv tanken reifen waschanlage autofahrt fahrstunde fahrschule',q().b('R',(6,56),(20,50),(32,30),(66,30),(80,50),(94,56),(94,72),(6,72)).b('L',(28,48),(36,36),(48,36),(48,48),w=2.4).b('L',(54,48),(54,36),(63,36),(72,48),w=2.4).c('K',26,74,10).c('S',26,74,4,w=0).c('K',74,74,10).c('S',74,74,4,w=0))
pic('zug','zug bahn bahnfahrt ice bahnhof zugfahrt pendeln',q().r('W',22,8,56,66,k=12).r('L',29,18,42,22,w=2.4).i((22,52),(78,52),w=6,c='R').c('Y',34,63,4,w=2).c('Y',66,63,4,w=2).i((32,76),(20,94),w=4,c='Z').i((68,76),(80,94),w=4,c='Z').i((26,86),(74,86),w=4,c='Z'))
pic('bus','bus straßenbahn tram haltestelle öpnv',q().r('Y',8,22,84,54,k=8).r('L',14,30,18,18,w=2.4).r('L',37,30,18,18,w=2.4).r('L',60,30,18,18,w=2.4).i((8,58),(92,58),w=3).c('K',28,78,9).c('K',72,78,9))
pic('flugzeug','flug fliegen flughafen flugzeug abflug',q().b('W',(8,62),(20,58),(48,52),(78,24),(92,16),(88,32),(62,60),(54,86),(44,90),(42,68),(24,74),(16,84),(10,82),(14,72)).b('B',(48,52),(24,34),(34,28),(66,38)).c('L',78,31,3,w=1.6))
pic('stadt','stadt innenstadt shoppen shopping bummeln kleidung klamotten kaufen',q().b('M',(16,34),(50,30),(84,34),(90,90),(50,93),(10,90)).i((34,42),(34,18),(50,8),(66,18),(66,42),w=4).i((40,62),(50,70),(60,62),w=3,c='W'))
pic('tisch','restaurant essen gehen dinner ausgehen reservierung brunch',q().c('W',50,52,28).c('C',50,52,17,w=2).i((12,20),(12,84),w=4,c='S').i((7,20),(7,36),(17,36),(17,20),w=2.4).i((88,20),(88,84),w=4,c='S').b('S',(86,18),(94,26),(94,48),(87,50),w=2.4))
# Freunde, Feiern
pic('kuchen','geburtstag kuchen geburtstagsfeier torte',q().b('P',(14,52),(50,46),(86,52),(86,86),(50,90),(14,86)).b('W',(12,52),(50,44),(88,52),(84,62),(74,58),(66,68),(56,60),(46,68),(36,59),(26,66),(14,60)).i((34,48),(34,28),w=5,c='B').i((50,46),(50,24),w=5,c='R').i((66,48),(66,28),w=5,c='G').c('Y',34,21,4,6,w=2).c('Y',50,17,4,6,w=2).c('Y',66,21,4,6,w=2))
pic('geschenk','geschenk geschenke weihnachten bescherung schenken nikolaus heiligabend',q().r('R',14,40,72,48).r('R',8,26,84,16).i((50,26),(50,88),w=8,c='Y').b('Y',(50,26),(34,24),(24,10),(40,8),(50,22)).b('Y',(50,26),(66,24),(76,10),(60,8),(50,22)))
pic('party','party feiern feier club disco silvester',q().b('B',(10,90),(34,34),(64,64)).i((22,62),(40,80),w=3,c='Y').i((28,48),(52,72),w=3,c='Y').i((56,34),(66,14),w=3.5,c='R').i((64,44),(88,34),w=3.5,c='G').c('Y',80,16,5,w=2).c('M',46,16,4,w=2).c('R',86,60,4,w=2).i((44,30),(36,18),w=3,c='O'))
pic('bier','bier kneipe bar trinken stammtisch biergarten feierabend',q().i((64,40),(84,40),(84,68),(64,70),w=6,c='S').b('A',(20,30),(66,30),(64,88),(24,88)).b('W',(14,30),(18,16),(32,20),(42,10),(54,18),(70,16),(72,32),(60,38),(50,32),(38,40),(26,34)).i((34,48),(35,76),w=3,c='O').i((50,48),(50,76),w=3,c='O'))
pic('kaffee','kaffee cafe café kaffee trinken frühstück frühstücken tee',q().b('W',(16,40),(46,38),(72,40),(70,72),(56,86),(32,86),(18,72)).i((72,48),(90,48),(86,68),(70,68),w=5).b('D',(20,44),(44,40),(68,44),(44,50),w=2).i((34,28),(30,18),(36,8),w=2.6,c='Z').i((52,28),(48,18),(54,8),w=2.6,c='Z'))
pic('kino','kino film netflix serie schauen filmabend popcorn',q().b('W',(22,42),(50,38),(78,42),(70,92),(30,92)).i((36,42),(39,91),w=6,c='R').i((64,42),(61,91),w=6,c='R').i((50,42),(50,91),w=6,c='R').c('Y',30,34,10).c('Y',48,26,11).c('Y',67,33,10).c('Y',56,38,8,w=2.4))
pic('zocken','zocken gaming spielen playstation xbox switch konsole pc spielen',q().b('Z',(20,30),(50,34),(80,30),(94,64),(86,80),(70,66),(30,66),(14,80),(6,64)).i((22,48),(38,48),w=5,c='W').i((30,40),(30,56),w=5,c='W').c('R',74,42,4,w=1.6).c('Y',66,50,4,w=1.6).c('G',82,50,4,w=1.6))
pic('musik','musik konzert festival üben gitarre klavier probe band singen',q().i((36,72),(36,20),(78,12),(78,62),w=5).i((36,30),(78,22),w=6).c('B',27,74,12,9).c('B',69,64,12,9))
pic('freunde','freunde treffen kumpel besuch leute verabredung date',q().c('P',32,30,13).c('N',68,28,13).b('B',(10,82),(16,54),(32,48),(48,54),(52,82)).b('O',(50,82),(54,54),(68,46),(86,54),(92,82)).i((28,31),(32,35),(37,31),w=2).i((64,29),(68,33),(73,29),w=2))
pic('familie','familie papa mama eltern oma opa bruder schwester vater mutter bei papa bei mama',q().r('C',16,48,68,42).b('R',(6,50),(50,14),(94,50),(50,47)).b('R',(50,82),(36,68),(38,58),(46,58),(50,64),(54,58),(62,58),(64,68)).r('Z',68,18,10,18))
pic('hund','hund gassi gassi gehen tierarzt haustier',q().b('N',(28,34),(50,26),(72,34),(76,58),(62,80),(50,84),(38,80),(24,58)).b('D',(30,34),(14,30),(8,54),(18,66),(26,52)).b('D',(70,34),(86,30),(92,54),(82,66),(74,52)).c('K',40,48,4,w=0).c('K',60,48,4,w=0).b('K',(43,62),(50,59),(57,62),(50,69),w=1).i((50,69),(50,75),w=2))
pic('katze','katze kater katzenklo füttern',q().b('O',(20,18),(36,32),(64,32),(80,18),(84,54),(70,80),(50,86),(30,80),(16,54)).c('W',37,52,7,w=2.4).c('W',63,52,7,w=2.4).c('K',37,53,3,w=0).c('K',63,53,3,w=0).i((44,66),(50,70),(56,66),w=2.6).i((24,64),(8,60),w=2).i((76,64),(92,60),w=2))
pic('kind','kinder babysitten kita kindergarten baby spielplatz',q().r('R',10,54,32,32).r('B',44,54,32,32).r('Y',28,20,32,32).i((40,42),(44,30),(48,42),w=3).i((20,64),(32,64),w=3,c='W').i((20,72),(32,72),w=3,c='W').c('W',60,70,7,w=2.4))
pic('herz','date jahrestag liebe hochzeit valentinstag romantisch',q().b('R',(50,86),(18,58),(10,36),(22,18),(42,20),(50,34),(58,20),(78,18),(90,36),(82,58)).i((24,34),(32,27),w=4,c='W'))
pic('blumen','blumen kaufen strauß friedhof muttertag',q().i((50,90),(50,48),w=3.5,c='G').i((50,80),(28,44),w=3.5,c='G').i((50,80),(72,44),w=3.5,c='G').c('R',50,36,13).c('M',26,38,11).c('Y',74,38,11).c('Y',50,36,4,w=0).b('N',(34,66),(50,72),(66,66),(58,94),(42,94)))
# Essen
pic('doener','döner kebab dürüm imbiss cheatday cheat day belohnung',q().b('O',(6,46),(14,26),(48,14),(84,24),(94,46),(50,50)).b('G',(8,46),(14,30),(26,38),(36,24),(48,34),(60,22),(72,34),(84,28),(92,45),(50,50)).b('D',(24,38),(42,34),(46,42),(28,46),w=2.4).b('D',(52,32),(74,34),(72,43),(54,42),w=2.4).c('R',20,45,6,w=2.4).c('R',62,45,6,w=2.4).i((24,36),(36,44),(48,36),(60,44),(74,38),w=4,c='W').b('A',(5,47),(50,52),(95,47),(88,72),(68,88),(50,91),(32,88),(12,72)).i((32,64),(37,62),w=3,c='C').i((52,70),(58,69),w=3,c='C').i((70,62),(75,60),w=3,c='C'))
pic('pizza','pizza pizza bestellen italiener',q().b('A',(12,20),(50,10),(88,20),(52,92)).b('N',(8,22),(50,8),(92,22),(88,30),(50,18),(12,30)).c('R',40,38,7,w=2.4).c('R',60,46,7,w=2.4).c('R',50,66,6,w=2.4).c('G',52,30,3,w=1.6))
pic('burger','burger fastfood mcdonalds',q().b('A',(14,42),(22,20),(50,12),(78,20),(86,42)).b('G',(8,46),(24,42),(50,48),(76,42),(92,46),(80,54),(64,50),(50,57),(36,50),(20,55)).r('D',12,55,76,12).b('A',(14,70),(86,70),(82,84),(50,88),(18,84)).c('C',38,27,2.5,w=0).c('C',56,24,2.5,w=0).c('C',66,32,2.5,w=0))
pic('eis','eis eisdiele eis essen',q().b('N',(28,46),(72,46),(50,94)).c('M',36,34,15).c('C',64,34,15).c('T',50,20,15).i((38,56),(56,78),w=2).i((60,54),(44,76),w=2))
pic('obst','obst gemüse gesund essen apfel',q().b('R',(50,34),(66,24),(86,34),(86,62),(68,88),(50,84),(32,88),(14,62),(14,34),(34,24)).i((50,34),(52,14),w=4,c='D').b('G',(53,20),(66,6),(82,10),(70,22)).i((26,40),(24,52),w=4,c='W'))
pic('wasser','wasser trinken trinken flasche',q().b('L',(36,28),(64,28),(70,44),(68,90),(50,93),(32,90),(30,44)).r('B',38,10,24,16).i((32,56),(50,60),(69,56),w=3,c='B').i((40,68),(40,80),w=3,c='W'))
pic('grillen','grillen grillabend bbq',q().b('Z',(12,42),(88,42),(76,66),(50,72),(24,66)).i((36,68),(26,92),w=4,c='Z').i((64,68),(74,92),w=4,c='Z').i((10,40),(90,40),w=4).i((26,32),(46,30),w=8,c='R').i((56,31),(76,33),w=8,c='D').i((38,20),(34,10),w=2.6,c='Z').i((60,20),(64,8),w=2.6,c='Z'))
pic('backen','backen plätzchen kuchen backen brot',q().b('N',(14,50),(26,30),(50,24),(74,30),(86,50),(80,76),(50,82),(20,76)).i((34,36),(40,50),w=3.5,c='C').i((50,32),(54,48),w=3.5,c='C').i((66,36),(68,50),w=3.5,c='C'))
# Technik, Projekte, Wetter
pic('code','coden programmieren code app bauen projekt github roblox timely',q().r('Z',8,14,84,72,k=6).i((30,36),(18,50),(30,64),w=5,c='G').i((70,36),(82,50),(70,64),w=5,c='G').i((58,30),(42,70),w=5,c='Y'))
pic('kamera','foto fotos fotografieren kamera video drehen shooting filmen',q().r('Z',8,30,84,54,k=8).b('Z',(34,30),(40,18),(60,18),(66,30)).c('L',50,57,19).c('B',50,57,10,w=2.4).c('R',80,40,4,w=1.6).c('W',45,51,3,w=0))
pic('fernsehen','fernsehen tv nachrichten tagesschau stream youtube video',q().r('Z',8,24,84,56,k=6).r('L',14,30,72,44,w=2).b('R',(42,42),(62,52),(42,63),w=2.4).i((34,8),(50,24),(66,8),w=3).i((30,90),(70,90),w=4))
pic('drucken','drucken scannen kopieren drucker ausdrucken dokument',q().r('W',28,8,44,28).b('S',(10,36),(90,36),(92,68),(8,68)).r('W',26,58,48,34).i((34,70),(64,70),w=2.4,c='B').i((34,80),(56,80),w=2.4,c='B').c('G',80,46,3.5,w=1.6))
pic('laden','aufladen laden akku ladekabel strom',q().r('W',14,28,64,44,k=6).r('S',79,40,9,20).b('G',(20,34),(46,33),(46,67),(20,66),w=2).b('Y',(54,18),(36,54),(50,53),(42,84),(68,44),(52,45)))
pic('sonne','sonne sommer sonnen strand draußen spazieren spaziergang park',q().c('Y',50,50,22).i((50,16),(50,6),w=4,c='O').i((50,94),(50,84),w=4,c='O').i((16,50),(6,50),w=4,c='O').i((94,50),(84,50),w=4,c='O').i((26,26),(18,18),w=4,c='O').i((74,26),(82,18),w=4,c='O').i((26,74),(18,82),w=4,c='O').i((74,74),(82,82),w=4,c='O'))
pic('regen','regen regenschirm wetter unwetter',q().b('B',(8,48),(20,22),(50,10),(80,22),(92,48),(78,42),(64,48),(50,42),(36,48),(22,42)).i((50,44),(50,82),(40,90),(32,82),w=4,c='D').i((16,62),(13,72),w=3,c='B').i((82,62),(79,74),w=3,c='B').i((70,72),(67,84),w=3,c='B'))
pic('schnee','schnee winter schnee schippen glatteis winterdienst',q().i((50,8),(50,92),w=5,c='B').i((14,29),(86,71),w=5,c='B').i((14,71),(86,29),w=5,c='B').i((40,14),(50,24),(60,14),w=3.5,c='B').i((40,86),(50,76),(60,86),w=3.5,c='B').c('L',50,50,8,w=2.6))
pic('feuer','heizung heizen warm kamin feuerwehr',q().b('R',(50,6),(66,30),(82,46),(80,74),(62,92),(38,92),(20,74),(22,50),(36,44),(38,24)).b('Y',(52,46),(66,64),(62,84),(40,84),(34,68),(46,62)))
pic('zelt','camping zelten zelt festivalwochenende',q().b('G',(6,84),(50,14),(94,84)).b('D',(36,84),(50,46),(64,84)).i((50,14),(50,6),w=3).i((2,86),(98,86),w=4,c='D'))
pic('stiefel','bundeswehr musterung kaserne karriereberatung wehrdienst grundausbildung zoll assessment',q().b('G',(30,8),(62,8),(62,50),(88,62),(92,80),(30,80)).i((26,84),(94,84),w=8,c='K').i((44,22),(60,20),w=2.6,c='Y').i((44,33),(60,31),w=2.6,c='Y').i((44,44),(60,42),w=2.6,c='Y'))
pic('pokal','ziel erfolg rekord wettkampf turnier gewinnen level',q().i((26,20),(10,22),(16,44),(32,46),w=4,c='O').i((74,20),(90,22),(84,44),(68,46),w=4,c='O').b('Y',(24,12),(76,12),(72,46),(50,62),(28,46)).i((50,62),(50,78),w=7,c='O').r('O',32,78,36,12).i((36,22),(38,36),w=3.5,c='W'))
pic('tagebuch','tagebuch logbuch journal aufschreiben reflektieren',q().r('T',18,10,62,80,k=5).i((28,10),(28,90),w=3).r('W',40,26,30,18,w=2.4).i((76,10),(76,90),w=5,c='R').i((46,35),(64,35),w=2.4))
pic('idee','idee nachdenken überlegen planen brainstorm plan recherchieren',q().b('Y',(50,8),(74,18),(80,42),(64,62),(62,74),(38,74),(36,62),(20,42),(26,18)).i((40,48),(46,40),(50,52),(55,40),(61,48),w=2.6).r('S',38,74,24,16))
pic('hammer','baustelle handwerk renovieren streichen malern bohren',q().i((24,90),(56,36),w=9,c='D').b('Z',(34,22),(60,8),(84,30),(74,44),(62,30),(44,38)))
pic('spenden','blutspende blutspenden plasma spenden',q().b('R',(50,8),(68,38),(78,60),(68,84),(50,92),(32,84),(22,60),(32,38)).i((36,58),(38,72),w=4.500,c='W'))
pic('impfung','impfung impfen spritze',q().i((22,78),(64,36),w=15).i((22,78),(64,36),w=10,c='L').i((64,36),(80,20),w=7,c='Z').i((72,12),(90,28),w=6,c='Z').i((22,78),(6,94),w=2.6).i((34,56),(42,64),w=2).i((44,46),(52,54),w=2))
pic('brille','optiker brille kontaktlinsen sehtest augen',q().c('L',26,52,18).c('L',74,52,18).i((44,50),(50,46),(56,50),w=4).i((8,48),(4,38),w=4).i((92,48),(96,38),w=4).i((18,46),(24,41),w=3.5,c='W').i((66,46),(72,41),w=3.5,c='W'))
pic('massage','massage physio physiotherapie rückenmassage sauna wellness spa',q().b('W',(12,60),(50,54),(88,60),(88,82),(50,86),(12,82)).i((12,70),(50,65),(88,70),w=2.4).i((30,44),(26,32),(34,20),w=3.5,c='T').i((50,40),(46,28),(54,14),w=3.5,c='T').i((70,44),(66,32),(74,20),w=3.5,c='T'))
pic('kirche','kirche gottesdienst hochzeit taufe konfirmation firmung beerdigung',q().b('C',(18,90),(18,54),(50,36),(82,54),(82,90)).b('B',(34,44),(50,16),(66,44)).i((50,16),(50,2),w=3).i((44,7),(56,7),w=3).r('D',42,66,16,24))
pic('klappe','theater museum ausstellung kunst galerie malen zeichnen',q().b('N',(14,44),(28,20),(56,12),(84,26),(90,54),(72,64),(62,58),(56,72),(62,86),(36,88),(16,70)).c('R',34,38,6,w=2).c('B',52,28,6,w=2).c('G',70,38,6,w=2).c('Y',30,58,6,w=2).c('W',46,74,5,w=2))
pic('angeln','angeln boot see segeln kanu',q().b('D',(8,64),(92,64),(78,86),(22,86)).i((46,64),(46,8),w=4,c='D').b('W',(50,12),(82,56),(50,58)).b('R',(42,18),(20,56),(42,57)).i((4,92),(26,88),(50,93),(74,88),(96,92),w=4,c='B'))
pic('reiten','reiten pferd reitstunde stall',q().b('D',(30,90),(28,56),(16,48),(10,34),(24,26),(38,14),(44,4),(50,16),(66,30),(74,60),(78,90)).i((50,16),(68,34),(78,62),w=7,c='K').c('K',34,28,3,w=0).c('K',15,37,2,w=0))
pic('schach','schach spieleabend brettspiel karten spielen',q().r('W',16,20,60,60).r('R',24,28,0.1,0.1,w=0).c('K',31,35,5,w=0).c('K',61,35,5,w=0).c('K',46,50,5,w=0).c('K',31,65,5,w=0).c('K',61,65,5,w=0).i((82,28),(90,34),(90,84),(34,90),w=3))
pic('demo','wahl wählen wahltag verein ehrenamt',q().r('B',14,48,72,42).i((34,54),(66,54),w=5).b('W',(36,8),(66,10),(64,52),(36,52)).i((44,22),(56,34),w=3.5,c='R').i((56,22),(44,34),w=3.5,c='R'))
pic('stern','besonderes wichtig highlight event',q().b('Y',(50,8),(61,36),(92,38),(68,57),(76,88),(50,70),(24,88),(32,57),(8,38),(39,36)))
pic('punkt','',q().b('A',(50,14),(76,26),(86,52),(74,78),(48,88),(22,76),(14,48),(26,24)).i((34,52),(46,66),(68,36),w=6))
if __name__=='__main__':
    out='/// Erzeugt von tools/art/katalog.py. Nicht von Hand ändern.\nenum PictureData {\n    static let raw = #"""\n'
    for n,(k,d) in P.items(): out+=f'    {n}|{k}|{d}\n'
    out+='    """#\n}\n'
    open('/home/claude/torque/TorqueCore/Sources/TorqueCore/PictureData.swift','w').write(out)
    src=open('/home/claude/design/gen/bau2.py').read();exec(src[src.index('def smooth'):src.index('def kreuz')])
    def draw(d):
        g=''
        for i,s in enumerate(d.split(';')):
            h,*r=s.split(' ');k,c,w=h[0],'#'+F[h[1]],float(h[2:]);p=[tuple(map(float,x.split(','))) for x in r]
            if k=='b': g+=area(p+[p[0]],c)+(ink(p+[p[0]],w,i+1) if w else '')
            if k=='a': g+=area(p,c)
            if k=='i':
                g+=(ink(p,w+3,i+1) if h[1]!='K' and w>=5 else '')+ink(p,w,i+1,c)
            if k=='d':
                (x,y),(a,b)=p;q_=[(x+a*math.cos(t*math.pi/4),y+b*math.sin(t*math.pi/4)) for t in range(8)];g+=area(q_+[q_[0]],c)+(ink(q_+[q_[0]],w,i+1) if w else '')
        return f'<svg viewBox="-4 -4 108 108" width="104" height="104">{g}</svg>'
    from playwright.sync_api import sync_playwright
    h=''.join(f'<div style="text-align:center;font:11px sans-serif">{draw(d)}<br>{n}</div>' for n,(k,d) in P.items())
    with sync_playwright() as p:
        g=p.chromium.launch().new_page(viewport=dict(width=1340,height=1080));g.set_content(f'<body style="margin:6px;display:grid;grid-template-columns:repeat(12,1fr);gap:4px">{h}');g.screenshot(path='/tmp/dz/kat.png')
    print(len(P),len(out))

//
//  IndexLists.swift
//  PRISM
//
//  La composition des indices proposés à la recherche. Relevée le 30 novembre 2026
//  (Euronext Paris, Amsterdam et Bruxelles : listes d'un courtier en ligne, rapprochées
//  des codes de cotation par leur code ISIN ; DAX et Euro Stoxx 50 : Wikipédia).
//  Une composition change plusieurs fois par an : elle se corrige dans l'app.
//

import Foundation

nonisolated enum IndexLists {
    static let cac40 = """
        AC.PA|Accor
        AI.PA|Air Liquide
        AIR.PA|Airbus
        MT.AS|ArcelorMittal
        CS.PA|AXA
        BNP.PA|BNP Paribas
        EN.PA|Bouygues
        BVI.PA|Bureau Veritas
        CAP.PA|Capgemini
        CA.PA|Carrefour
        ACA.PA|Crédit Agricole
        BN.PA|Danone
        DSY.PA|Dassault Systèmes
        FGR.PA|Eiffage
        ENGI.PA|Engie
        EL.PA|EssilorLuxottica
        ERF.PA|Eurofins Scientific
        ENX.PA|Euronext
        RMS.PA|Hermès
        KER.PA|Kering
        OR.PA|L'Oréal
        LR.PA|Legrand
        MC.PA|LVMH
        ML.PA|Michelin
        ORA.PA|Orange
        RI.PA|Pernod Ricard
        PUB.PA|Publicis
        RNO.PA|Renault
        SAF.PA|Safran
        SGO.PA|Saint-Gobain
        SAN.PA|Sanofi
        SU.PA|Schneider Electric
        GLE.PA|Société Générale
        STLAP.PA|Stellantis
        STMPA.PA|STMicroelectronics
        HO.PA|Thales
        TTE.PA|TotalEnergies
        URW.PA|Unibail-Rodamco-Westfield
        VIE.PA|Veolia
        DG.PA|Vinci
        """

    static let next20 = """
        ABVX.PA|Abivax
        ALO.PA|Alstom
        AMUN.PA|Amundi
        AKE.PA|Arkema
        BIM.PA|bioMérieux
        AM.PA|Dassault Aviation
        EDEN.PA|Edenred
        GTT.PA|Gaztransport et Technigaz
        GET.PA|Getlink
        IPN.PA|Ipsen
        LI.PA|Klépierre
        NEX.PA|Nexans
        RXL.PA|Rexel
        DIM.PA|Sartorius Stedim
        SCR.PA|Scor
        SW.PA|Sodexo
        SOI.PA|Soitec
        SPIE.PA|SPIE
        TE.PA|Technip Energies
        TEP.PA|Teleperformance
        """

    static let mid60 = """
        AF.PA|Air France-KLM
        ATE.PA|Alten
        APAM.AS|Aperam
        ARG.PA|Argan
        ATO.PA|Atos Group
        AYV.PA|Ayvens
        ADP.PA|Aéroports de Paris
        BB.PA|BIC
        BOL.PA|Bolloré
        CARM.PA|Carmila
        CLARI.PA|Clariane
        COFA.PA|Coface
        COV.PA|Covivio
        DBV.PA|DBV Technologies
        DBG.PA|Derichebourg
        ELIS.PA|Elis
        EMEIS.PA|Emeis
        ERA.PA|Eramet
        RF.PA|Eurazeo
        ETL.PA|Eutelsat Communications
        EXA.PA|Exail Technologies
        EXENS.PA|Exosens
        FDJU.PA|FDJ
        FRVIA.PA|Forvia
        GFC.PA|Gecina
        GNFT.PA|Genfit
        ICAD.PA|Icade
        IDL.PA|ID Logistics
        NK.PA|Imerys
        IVA.PA|Inventiva
        IPS.PA|Ipsos
        DEC.PA|JCDecaux
        FII.PA|Lisi
        MMT.PA|M6
        MAU.PA|Maurel et Prom
        MEDCL.PA|Medincell
        MERY.PA|Mercialys
        MRN.PA|Mersen
        NANO.PA|Nanobiotix
        OPM.PA|OPmobility
        PLX.PA|Pluxee
        RUI.PA|Rubis
        RCO.PA|Rémy Cointreau
        SK.PA|SEB
        SESG.PA|SES
        SOLB.BR|Solvay
        SOP.PA|Sopra Steria Group
        TFI.PA|TF1
        TRI.PA|Trigano
        UBI.PA|Ubisoft
        FR.PA|Valeo
        VK.PA|Vallourec
        VLA.PA|Valneva
        VCT.PA|Vicat
        VIRP.PA|Virbac
        VIRI.PA|Viridien
        VIV.PA|Vivendi
        VU.PA|VusionGroup
        MF.PA|Wendel
        WLN.PA|Worldline
        """

    static let small = """
        AXW.PA|74Software
        AB.PA|AB Science
        ABCA.PA|ABC Arbitrage
        ABEO.PA|Abeo
        ABNX.PA|Abionyx Pharma
        EOS.PA|Acteos
        ADOC.PA|Adocia
        AELIS.PA|Aelis Farma
        AKW.PA|Akwel
        ALTA.PA|Altarea
        ANTIN.PA|Antin Infrastructure Partners
        ARAMI.PA|Aramis Group
        PRC.PA|Artmarket.com
        ASY.PA|Assystem
        ATEME.PA|Ateme
        AUB.PA|Aubay
        AVT.PA|Avenir Telecom
        BLC.PA|Bastide Le Confort Médical
        BIG.PA|Bigben Interactive
        BON.PA|Bonduelle
        BEN.PA|Bénéteau
        CVX.PA|Carvolix
        CO.PA|Casino Guichard
        COH.PA|Coheris
        BGO.PA|Compagnie Chargeurs Invest
        CDA.PA|Compagnie des Alpes
        DKUPL.PA|Dékuple
        EKI.PA|Ekinops
        ELIOR.PA|Elior Group
        EQS.PA|Equasens
        EAPI.PA|Euroapi
        EXPL.PA|Explosifs et Produits Chimiques
        FGA.PA|Figeac Aero
        FNAC.PA|Fnac Darty
        SIGHT.PA|Gensight Biologics
        GLO.PA|GL Events
        GRVO.PA|Graines Voltz
        SFPI.PA|Groupe SFPI
        GBT.PA|Guerbet
        GUI.PA|Guillemot Corporation
        HCO.PA|HighCo
        HDF.PA|Hydrogène de France
        INF.PA|Infotel
        IPH.PA|Innate Pharma
        ITP.PA|Interparfums
        JCQ.PA|Jacquet Metals
        KOF.PA|Kaufman & Broad
        FDE.PA|La Française de l'Énergie
        LACR.PA|Lacroix Group
        LAT.PA|Latécoère
        LSS.PA|Lectra
        LHYFE.PA|Lhyfe
        LIN.PA|Linedata Services
        LBIRD.PA|Lumibird
        MAAT.PA|MaaT Pharma
        VRAP.PA|Maison Pommery
        MDM.PA|Maisons du Monde
        MTU.PA|Manitou BF
        MEMS.PA|Memscap
        MHM.PA|MyHotelMatch
        NACON.PA|Nacon
        NRO.PA|Neurones
        NXI.PA|Nexity
        ES.PA|North Atlantic Energies
        OREGE.PA|Orege
        OSE.PA|OSE Immunotherapeutics
        OVH.PA|OVHcloud
        PARRO.PA|Parrot
        PEUG.PA|Peugeot Invest
        VAC.PA|Pierre et Vacances
        PLNW.PA|Planisware
        POXEL.PA|Poxel
        QDT.PA|Quadient
        RBT.PA|Robertet
        SMCP.PA|SMCP
        LOCAL.PA|Solocal Group
        S30.PA|Solutions 30
        SRP.PA|SRP Groupe
        STF.PA|STEF
        SWP.PA|Sword Group
        SCHP.PA|Séché Environnement
        TFF.PA|TFF Group
        TKO.PA|Tikehau Capital
        EC.PA|TotalEnergies EP Gabon
        TNG.PA|Transgene
        VANTI.PA|Vantiva
        VRLA.PA|Verallia
        VMX.PA|Verimatrix
        VETO.PA|Vetoquinol
        VIL.PA|Viel et Compagnie
        VLTSA.PA|Voltalia
        WAGA.PA|Waga Energy
        WAVE.PA|Wavestone
        XFAB.PA|X-Fab Silicon Foundries
        ELEC.PA|Électricité de Strasbourg
        """

    static let aex = """
        AALB.AS|Aalberts
        ABN.AS|ABN Amro
        ADYEN.AS|Adyen
        AGN.AS|Aegon
        AD.AS|Ahold Delhaize
        AKZA.AS|Akzo Nobel
        MT.AS|ArcelorMittal
        ASM.AS|ASM International
        ASML.AS|ASML
        ASRNL.AS|ASR Nederland
        BESI.AS|BE Semiconductor
        CVC.AS|CVC Capital Partners
        DSFIR.AS|DSM-Firmenich
        EXO.AS|Exor
        HEIA.AS|Heineken
        IMCD.AS|IMCD
        INGA.AS|ING
        INPST.AS|InPost
        KPN.AS|KPN
        NN.AS|NN Group
        PHIA.AS|Philips
        PRX.AS|Prosus
        REN.AS|RELX
        SBMO.AS|SBM Offshore
        SHELL.AS|Shell
        MICC.AS|The Magnum Ice Cream Company
        UNA.AS|Unilever
        UMG.AS|Universal Music Group
        WDP.BR|Warehouses De Pauw
        WKL.AS|Wolters Kluwer
        """

    static let bel20 = """
        ACKB.BR|Ackermans & van Haaren
        AED.BR|Aedifica
        AGS.BR|Ageas
        ABI.BR|Anheuser-Busch InBev
        APAM.AS|Aperam
        ARGX.BR|Argenx
        AZE.BR|Azelis
        DIE.BR|D'Ieteren
        ELI.BR|Elia Group
        GBLB.BR|Groupe Bruxelles Lambert
        KBC.BR|KBC
        LOTB.BR|Lotus Bakeries
        MELE.BR|Melexis
        MONT.BR|Montea
        SOF.BR|Sofina
        SOLB.BR|Solvay
        SYENS.BR|Syensqo
        UCB.BR|UCB
        UMI.BR|Umicore
        WDP.BR|Warehouses De Pauw
        """

    /// Sociétés dont le siège statutaire est hors de l'Union et de l'Espace économique européen (d'après leur code ISIN).
    static let outsideEurope: Set<String> = ["AGN.AS", "CVC.AS", "DSFIR.AS", "EC.PA", "REN.AS", "SHELL.AS", "UNA.AS"]

    /// Foncières cotées à régime fiscal propre (SIIC en France, SIR en Belgique), exclues du PEA.
    static let listedRealEstate: Set<String> = ["URW.PA", "LI.PA", "GFC.PA", "COV.PA", "ICAD.PA", "MERY.PA", "CARM.PA", "ARG.PA", "ALTA.PA", "AED.BR", "WDP.BR", "MONT.BR"]
}
